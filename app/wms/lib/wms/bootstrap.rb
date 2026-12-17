module Wms
  # D15. 최초 관리자 계정을 한 번만 생성하는 초기화(bootstrap) 모듈.
  # wms_user 테이블이 비어 있지 않으면 실행을 거부한다.
  # 시스템 계정(issuer urn:wms:bootstrap)은 DISABLED 상태로 생성되며, 권한 부여자(grantor)로만 기록에 나타난다.
  # uq_bootstrap 유니크 제약이 두 번째 실행을 차단한다.
  module Bootstrap
    # 실행 결과: 생성된 관리자 user_id 와 부여된 grant_id 목록.
    Result = Struct.new(:admin_user_id, :grant_ids)

    # issuer:  관리자의 외부 발급자
    # subject: 관리자의 외부 식별자
    # scopes:  [[warehouse_id, owner_id], ...] 형태의 정수 쌍 배열 (USER_ADMIN 권한을 부여할 범위)
    #
    # ServiceError 코드:
    #   FIELDS(문자열 누락) / SCOPE(범위 형식 오류 또는 존재하지 않는 창고·화주) /
    #   RESERVED(예약된 issuer 사용) / NOT_EMPTY(이미 사용자가 존재) / ALREADY_BOOTSTRAPPED(중복 실행)
    def self.call(issuer:, subject:, scopes:)
      raise ServiceError, "FIELDS" unless [issuer, subject].all? { |v| v.is_a?(String) && !v.strip.empty? }
      raise ServiceError, "SCOPE" if scopes.empty? || scopes.any? { |s| !(s.is_a?(Array) && s.size == 2 && s.all?(Integer)) }
      raise ServiceError, "RESERVED" if issuer == UserAdmin::RESERVED_ISSUER

      # 사용자·권한·감사 행을 한 트랜잭션으로 묶어 전부 성공하거나 전부 취소되게 한다.
      ActiveRecord::Base.transaction do
        # 트랜잭션 안에서 비어 있음을 다시 확인한다 (동시 실행 방어).
        raise ServiceError, "NOT_EMPTY" unless Sql.value("SELECT count(*) FROM wms_user").to_i.zero?

        now = Clock.now_ms
        # 기존(legacy) 증빙이 이미 행위자로 사용 중인 번호는 재사용하지 않는다 (D6 번호 부여 규칙).
        base = [Sql.value("SELECT max(counted_by) FROM count_evidence").to_i, Sql.value("SELECT max(approved_by) FROM count_evidence").to_i].max
        # 시스템 계정: 로그인할 수 없도록 DISABLED 로 생성한다.
        system_id = Sql.insert("wms_user", user_id: base + 1, issuer: UserAdmin::RESERVED_ISSUER, subject: "system",
                                           status: "DISABLED", created_at: now, disabled_at: now)
        # 최초 관리자 계정은 ACTIVE 로 생성한다.
        admin_id = Sql.insert("wms_user", user_id: base + 2, issuer: issuer, subject: subject, status: "ACTIVE", created_at: now)
        # 중복 범위를 제거한 뒤 범위마다 USER_ADMIN 권한을 부여하고 감사 행을 남긴다.
        grants = scopes.uniq.map do |warehouse_id, owner_id|
          id = Sql.insert("scope_grant", user_id: admin_id, warehouse_id: warehouse_id, owner_id: owner_id,
                                         role_code: "USER_ADMIN", valid_from: now, granted_by: system_id)
          Audit.write!(kind: "GRANTED", action_code: "USER_ADMIN", actor_id: system_id, checked_user_id: admin_id,
                       grant_id: id, warehouse_id: warehouse_id, owner_id: owner_id, reason_code: "USER_ADMIN", channel: "OPS")
          id
        end
        # 초기화 완료 자체를 나타내는 감사 행을 마지막에 남긴다.
        Audit.write!(kind: "BOOTSTRAP", action_code: "BOOTSTRAP", actor_id: system_id, checked_user_id: admin_id,
                     reason_code: "BOOTSTRAP", channel: "OPS")
        Result.new(admin_id, grants)
      end
    rescue ActiveRecord::RecordNotUnique
      # uq_bootstrap 위반: 다른 프로세스가 먼저 초기화를 마쳤다.
      raise ServiceError, "ALREADY_BOOTSTRAPPED"
    rescue ActiveRecord::InvalidForeignKey
      # 존재하지 않는 창고/화주를 가리키는 범위.
      raise ServiceError, "SCOPE"
    end
  end
end
