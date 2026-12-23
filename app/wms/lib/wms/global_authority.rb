module Wms
  # D17. 전역 계정 권한(ACCOUNT_ADMIN).
  # 저장되는 역할이 아니며 grant 행도 아니다. 다음 두 조건을 동시에 만족하는 동안에만 보유한다:
  #   (a) 서버 설정이 해당 사용자의 외부 신원 쌍 (issuer, subject) 을 나열하고 있고,
  #   (b) 대응하는 wms_user 행이 지금 ACTIVE 이다.
  # 계정 관리(생성/비활성/활성화, USER_ADMIN 권한 부여)에만 효력이 있으며 업무 권한은 주지 않는다.
  # 누락, 형식 오류, 비활성은 모두 "전역 권한 아님"으로 처리한다 (fail closed).
  # 요청 본문, 일반 권한, BOOTSTRAP 이력은 판단에 전혀 관여하지 않는다.
  #
  # 설정: Rails.configuration.x.wms.account_admins. [issuer, subject] 쌍의 배열이거나,
  # 그런 배열을 돌려주는 call 가능 객체(테스트용 대역)이다.
  # 운영 값은 환경변수(WMS_ACCOUNT_ADMINS, JSON 배열)에서 가져오며 저장소에 커밋하지 않는다.
  module GlobalAuthority
    # ADR-DEV-029: 운영에서 유지할 ACTIVE 전역 관리자 수. bin/wms_account_admin_status 가 점검한다.
    MINIMUM_ACTIVE = 2

    module_function

    # 설정된 [issuer, subject] 쌍 목록을 검증하여 반환한다.
    # 전부 아니면 전무(all or nothing): 유효한 항목 사이에 형식이 잘못된 항목이 하나라도 있으면 설정 전체를 무효로 한다.
    # 절반만 읽히는 설정은 누구를 가리키는지 신뢰할 수 없기 때문이다.
    # 로그에는 개수만 남기며 issuer 나 subject 값은 남기지 않는다.
    def configured_pairs
      raw = Rails.configuration.x.wms.account_admins
      # call 가능한 객체이면 실행하여 실제 값을 얻는다.
      raw = raw.call if raw.respond_to?(:call)
      return [] unless raw.is_a?(Array)

      bad = raw.count { |entry| !valid_entry?(entry) }
      if bad.positive?
        Rails.logger.warn("[wms] account_admins setting refused: entries=#{raw.size} invalid=#{bad}")
        return []
      end
      raw.uniq
    rescue StandardError => e
      Rails.logger.warn("[wms] account_admins setting refused: #{e.class}")
      [] # 고장 난 대역이나 설정은 절대 권한으로 인정하지 않는다
    end

    # 한 항목이 유효한지 검사한다: 비어 있지 않은 문자열 2개이고, 예약된 시스템 issuer 가 아니어야 한다.
    def valid_entry?(entry)
      entry.is_a?(Array) && entry.size == 2 && entry.all? { |v| v.is_a?(String) && !v.strip.empty? } &&
        entry.first != UserAdmin::RESERVED_ISSUER
    end

    # (issuer, subject) 쌍이 전역 권한자로 설정되어 있는지 확인한다 (DB 상태는 보지 않음).
    def configured?(issuer, subject) = configured_pairs.include?([issuer, subject])

    # user_id 가 현재 전역 권한을 보유한 ACTIVE 사용자인지 확인한다. DB 를 매번 읽는다.
    def account_admin?(user_id)
      user = Grants.user(user_id)
      !!user && user[:status] == "ACTIVE" && configured?(user[:issuer], user[:subject])
    end

    # 지금 전역 권한을 보유한 ACTIVE 사용자들의 user_id 목록
    # (마지막 관리자 보호 규칙과 운영 점검에 사용).
    def active_admin_ids
      configured_pairs.filter_map do |issuer, subject|
        Sql.value("SELECT user_id FROM wms_user WHERE issuer=? AND subject=? AND status='ACTIVE'", issuer, subject)
      end
    end

    # 개수만 반환하며 신원 값은 절대 반환하지 않는다:
    # 설정된 쌍의 수(configured)와 그중 ACTIVE 사용자로 확인되는 수(active).
    def status = { configured: configured_pairs.size, active: active_admin_ids.size }
  end
end
