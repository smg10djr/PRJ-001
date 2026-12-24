module Wms
  # 사용자/권한(grant)의 현재 상태를 읽는 모듈.
  # 항상 데이터베이스에서 직접 읽으며 캐시하지 않는다 (D12). 권한 회수가 즉시 반영되어야 하기 때문이다.
  module Grants
    # user_id 에 해당하는 wms_user 행을 심볼 키 해시로 반환한다. 없으면 nil.
    def self.user(user_id) = Sql.one("SELECT * FROM wms_user WHERE user_id=?", user_id)

    # 사용자가 존재하고 상태가 ACTIVE 이면 true.
    def self.active_user?(user_id) = user(user_id)&.dig(:status) == "ACTIVE"

    # 한 사용자가 특정 창고/화주 쌍에서 보유한, `action` 을 허용하는 유효(미회수) 권한 목록.
    # grant_id 가 작은 것부터 정렬하여 반환한다 (여러 역할이 해당될 때 가장 오래된 권한이 먼저 선택됨).
    # 사용자가 ACTIVE 가 아니면 권한이 있어도 빈 배열이다.
    def self.open_for(user_id, warehouse_id, owner_id, action)
      roles = Roles.roles_for(action)
      return [] if roles.empty?

      # IN 절의 자리표시자 개수는 역할 수에 맞춰 만들고, 값은 모두 바인딩으로 전달한다.
      Sql.all(<<~SQL, user_id, warehouse_id, owner_id, *roles)
        SELECT g.* FROM scope_grant g JOIN wms_user u ON u.user_id=g.user_id
        WHERE g.user_id=? AND g.warehouse_id=? AND g.owner_id=? AND g.revoked_at IS NULL AND u.status='ACTIVE'
          AND g.role_code IN (#{(['?'] * roles.size).join(',')})
        ORDER BY g.user_id, g.grant_id
      SQL
    end

    # 재고 기준정보나 입고 문서가 있는 모든 창고/화주 쌍에서 `action` 권한이 있으면 true (ADR-DEV-026, 엔진의 업무일 명령과 같은 기준).
    def self.every_pair?(user_id, action)
      return false unless any_open?(user_id, action) # 역할이 없는 사용자 때문에 전체 쌍을 읽지 않는다

      pairs = BusinessEngine::BusinessDays.scopes
      pairs.any? && pairs.all? { |pair| open_for(user_id, pair[:warehouse_id], pair[:owner_id], action).any? }
    end

    # 창고/화주 쌍과 무관하게, 사용자가 `action` 을 허용하는 유효 권한을 하나라도 갖고 있으면 true.
    # (계정 수준 관리처럼 특정 쌍이 정해지지 않은 작업에서 사용)
    def self.any_open?(user_id, action) = any_role?(user_id, Roles.roles_for(action))

    # 창고/화주 쌍과 무관하게, 사용자가 이 역할 중 하나라도 유효하게 갖고 있으면 true. roles 는 비어 있으면 안 된다.
    def self.any_role?(user_id, roles)
      !Sql.value(<<~SQL, user_id, *roles).nil?
        SELECT 1 FROM scope_grant g JOIN wms_user u ON u.user_id=g.user_id
        WHERE g.user_id=? AND g.revoked_at IS NULL AND u.status='ACTIVE'
          AND g.role_code IN (#{(['?'] * roles.size).join(',')}) LIMIT 1
      SQL
    end
  end
end
