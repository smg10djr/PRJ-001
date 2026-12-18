module Wms
  # D11, D12, D17. 계정 및 권한(grant) 관리.
  # 각 메서드는 하나의 트랜잭션이며, 그 안에서 행위자(actor)의 권한을 다시 확인한다.
  #   전역(GlobalAuthority, ACCOUNT_ADMIN): create_user!, disable!, enable!, 모든 쌍에 대한 모든 권한, USER_ADMIN 권한 부여.
  #   USER_ADMIN 만 보유: 자신이 가진 정확한 (창고, 화주) 쌍에 대한 일반 역할 grant!/revoke! 만 가능. 그 외는 불가.
  #   누구도 불가: 자기 자신에 대한 관리, 저장된 역할로서의 ACCOUNT_ADMIN.
  # 시간은 서버 시간(Wms::Clock)이다. 행은 INSERT 되거나 조건부로 UPDATE 될 뿐이다 (삭제 없음).
  module UserAdmin
    # 시스템(bootstrap) 계정 전용 예약 issuer. 외부 신원이 이 값을 사용할 수 없다.
    RESERVED_ISSUER = "urn:wms:bootstrap".freeze
    # Q18: 동시 생성으로 번호가 겹쳤을 때의 최대 시도 횟수(최초 포함).
    USER_ID_ATTEMPTS = 3

    class << self
      # 새 사용자를 ACTIVE 상태로 생성하고 user_id 를 반환한다. 전역 권한이 필요하다.
      # ServiceError: DENIED / FIELDS / RESERVED / USER_EXISTS(같은 issuer+subject 가 이미 있음)
      def create_user!(actor, issuer:, subject:)
        attempts = 0
        begin
          attempts += 1
          insert_user!(actor, issuer, subject)
        rescue ActiveRecord::RecordNotUnique
          # ADR-DEV-018 Q18: 유일 위반을 모두 USER_EXISTS 로 바꾸지 않는다. 같은 issuer+subject 가 있으면 USER_EXISTS,
          # 아니면 동시 생성이 같은 max+1 번호를 먼저 가져간 것(PostgreSQL)이므로 새 번호로 다시 시도한다(DDL 변경 없음).
          raise ServiceError, "USER_EXISTS" if Sql.value("SELECT 1 FROM wms_user WHERE issuer=? AND subject=?", issuer, subject)
          retry if attempts < USER_ID_ATTEMPTS
          raise
        end
      end

      # create_user! 의 트랜잭션 한 번.
      def insert_user!(actor, issuer, subject)
        tx do
          require_global!(actor)
          raise ServiceError, "FIELDS" unless [issuer, subject].all? { |v| v.is_a?(String) && !v.strip.empty? }
          raise ServiceError, "RESERVED" if issuer == RESERVED_ISSUER

          id = next_user_id
          Sql.insert("wms_user", user_id: id, issuer: issuer, subject: subject, status: "ACTIVE", created_at: Clock.now_ms)
          Audit.write!(kind: "USER_CREATED", action_code: "USER_ADMIN", actor_id: actor, checked_user_id: id)
          id
        end
      end
      private :insert_user!

      # user_id 사용자에게 (창고, 화주) 쌍에 대한 역할 권한을 부여하고 grant_id 를 반환한다.
      # ServiceError: RESERVED_ROLE / ROLE(없는 역할) / DENIED / ID / SELF_ADMIN(본인에게 부여) /
      #               USER_STATE(대상이 ACTIVE 아님) / GRANT_EXISTS(같은 권한이 이미 있음)
      def grant!(actor, user_id:, warehouse_id:, owner_id:, role:)
        tx do
          # ACCOUNT_ADMIN 은 설정으로만 부여되며 저장 가능한 역할이 아니다.
          raise ServiceError, "RESERVED_ROLE" if role == "ACCOUNT_ADMIN"
          raise ServiceError, "ROLE" unless Roles.role?(role)
          require_admin!(actor, warehouse_id, owner_id, role)
          require_user_id!(user_id)
          raise ServiceError, "SELF_ADMIN" if actor == user_id
          raise ServiceError, "USER_STATE" unless Grants.active_user?(user_id)

          now = Clock.now_ms
          id = Sql.insert("scope_grant", user_id: user_id, warehouse_id: warehouse_id, owner_id: owner_id, role_code: role,
                                         valid_from: now, granted_by: actor)
          Audit.write!(kind: "GRANTED", action_code: "USER_ADMIN", actor_id: actor, checked_user_id: user_id, grant_id: id,
                       warehouse_id: warehouse_id, owner_id: owner_id, reason_code: role)
          id
        end
      rescue ActiveRecord::RecordNotUnique
        raise ServiceError, "GRANT_EXISTS"
      end

      # grant_id 권한을 회수하고 grant_id 를 반환한다. 행을 지우지 않고 revoked_at 만 기록한다.
      # ServiceError: NOT_FOUND / DENIED / SELF_ADMIN(본인 권한 회수) / GRANT_STATE(이미 회수됨)
      def revoke!(actor, grant_id:)
        tx do
          grant = Sql.one("SELECT * FROM scope_grant WHERE grant_id=?", grant_id)
          raise ServiceError, "NOT_FOUND" unless grant
          # 대상 권한의 정확한 (창고, 화주, 역할) 기준으로 행위자 권한을 확인한다.
          require_admin!(actor, grant[:warehouse_id], grant[:owner_id], grant[:role_code])
          raise ServiceError, "SELF_ADMIN" if actor == grant[:user_id]

          revoke_row!(grant, actor)
          grant_id
        end
      end

      # 사용자를 비활성화(DISABLED)하고 보유한 모든 유효 권한을 회수한다. 전역 권한이 필요하다.
      # ServiceError: DENIED / ID / SELF_ADMIN / NOT_FOUND / USER_STATE(이미 비활성)
      def disable!(actor, user_id:)
        tx do
          require_global!(actor)
          require_user_id!(user_id)
          raise ServiceError, "SELF_ADMIN" if actor == user_id
          target = Grants.user(user_id)
          raise ServiceError, "NOT_FOUND" unless target
          # 마지막 전역 관리자를 잃는 일은 여기서 발생하지 않는다: 행위자 자신이 ACTIVE 전역 관리자이고
          # 자기 비활성화는 거부되므로, 최소한 행위자는 남는다.
          now = Clock.now_ms
          # 조건부 UPDATE(status='ACTIVE')로 동시 변경을 막고, 영향 행 수로 성공 여부를 판단한다.
          # disabled_at 이 created_at 보다 앞서지 않도록 두 값 중 큰 값을 쓴다.
          changed = Sql.run("UPDATE wms_user SET status='DISABLED', disabled_at=? WHERE user_id=? AND status='ACTIVE'",
                            [now, target[:created_at]].max, user_id)
          raise ServiceError, "USER_STATE" unless changed == 1

          # 아직 회수되지 않은 모든 권한을 grant_id 순으로 회수한다 (각각 REVOKED 감사 행을 남김).
          Sql.all("SELECT * FROM scope_grant WHERE user_id=? AND revoked_at IS NULL ORDER BY grant_id", user_id)
             .each { |grant| revoke_row!(grant, actor) }
          Audit.write!(kind: "USER_DISABLED", action_code: "USER_ADMIN", actor_id: actor, checked_user_id: user_id)
          user_id
        end
      end

      # 비활성 사용자를 다시 ACTIVE 로 되돌린다. 전역 권한이 필요하다.
      # 재활성화해도 과거 권한은 되살아나지 않는다 (D11). 필요하면 권한을 새로 부여해야 한다.
      # ServiceError: DENIED / ID / SELF_ADMIN / NOT_FOUND / RESERVED(시스템 계정) / USER_STATE(이미 ACTIVE)
      def enable!(actor, user_id:)
        tx do
          require_global!(actor)
          require_user_id!(user_id)
          raise ServiceError, "SELF_ADMIN" if actor == user_id
          target = Grants.user(user_id)
          raise ServiceError, "NOT_FOUND" unless target
          raise ServiceError, "RESERVED" if target[:issuer] == RESERVED_ISSUER

          changed = Sql.run("UPDATE wms_user SET status='ACTIVE', disabled_at=NULL WHERE user_id=? AND status='DISABLED'", user_id)
          raise ServiceError, "USER_STATE" unless changed == 1

          Audit.write!(kind: "USER_ENABLED", action_code: "USER_ADMIN", actor_id: actor, checked_user_id: user_id)
          user_id
        end
      end

      private

      # 블록을 하나의 DB 트랜잭션으로 실행한다. 블록에서 예외가 나면 모든 변경이 취소된다.
      def tx(&block) = ActiveRecord::Base.transaction(&block)

      # 증빙 서비스와 같은 규칙: id 는 반드시 Integer 여야 한다. "5" 같은 문자열이면
      # SELF_ADMIN 비교(5 != "5")를 빠져나가 데이터베이스에서는 다른 값으로 취급될 수 있기 때문이다.
      def require_user_id!(user_id)
        raise ServiceError, "ID" unless user_id.is_a?(Integer)
      end

      # 계정 수준 작업: 전역 권한만 허용한다. 어떤 쌍에 대한 USER_ADMIN 권한도 여기서는 인정되지 않는다.
      def require_global!(actor)
        raise ServiceError, "DENIED" unless GlobalAuthority.account_admin?(actor)
      end

      # 정확히 한 (창고, 화주) 쌍에 대한 권한 작업.
      # 전역 권한자는 모든 쌍과 모든 일반 역할을 다룰 수 있다.
      # USER_ADMIN 보유자는 자신이 가진 쌍에서만, 그리고 USER_ADMIN 역할 자체가 아닌 역할만 다룰 수 있다.
      # 권한이 하나도 없는(빈 집합) 경우에는 누구도 자격을 얻지 못한다.
      def require_admin!(actor, warehouse_id, owner_id, role)
        return if GlobalAuthority.account_admin?(actor)

        ok = role != "USER_ADMIN" && Grants.open_for(actor, warehouse_id, owner_id, "USER_ADMIN").any?
        raise ServiceError, "DENIED" unless ok
      end

      # 새 user_id 를 계산한다: wms_user 의 최대값과, 기존(legacy) 증빙이 행위자로 이미 쓴 번호
      # (counted_by, approved_by) 의 최대값 중 가장 큰 값 + 1. 기존 증빙의 행위자 번호와 겹치지 않게 한다.
      def next_user_id
        ids = Sql.value("SELECT max(user_id) FROM wms_user").to_i
        counted = Sql.value("SELECT max(counted_by) FROM count_evidence").to_i
        approved = Sql.value("SELECT max(approved_by) FROM count_evidence").to_i
        [ids, counted, approved].max + 1
      end

      # 권한 한 건을 회수하고 REVOKED 감사 행을 남긴다.
      # revoked_at 이 valid_from 보다 앞서지 않도록 두 값 중 큰 값을 쓴다.
      # 이미 회수된 행이면(영향 행 수가 1이 아니면) GRANT_STATE 로 거부한다.
      def revoke_row!(grant, actor)
        now = [Clock.now_ms, grant[:valid_from]].max
        changed = Sql.run("UPDATE scope_grant SET revoked_at=?, revoked_by=? WHERE grant_id=? AND revoked_at IS NULL",
                          now, actor, grant[:grant_id])
        raise ServiceError, "GRANT_STATE" unless changed == 1

        Audit.write!(kind: "REVOKED", action_code: "USER_ADMIN", actor_id: actor, checked_user_id: grant[:user_id],
                     grant_id: grant[:grant_id], warehouse_id: grant[:warehouse_id], owner_id: grant[:owner_id],
                     reason_code: grant[:role_code])
      end
    end
  end
end
