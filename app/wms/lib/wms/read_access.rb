module Wms
  # P09-04 Q7: the permission rule of the read paths, one place for the JSON API and the screens. A refused read writes
  # one DENIED row in its own transaction (AuditReadRefusal for the audit read, ReadRefusal for the two stock reads).
  # A permitted read writes nothing (AU-07).
  module ReadAccess
    module_function

    # true when one of `actions` is open for the user on the pair; otherwise records the refusal and returns false.
    def allowed?(principal, warehouse_id, owner_id, actions:, refusal:)
      return true if actions.any? { |action| Grants.open_for(principal.user_id, warehouse_id, owner_id, action).any? }

      if refusal == AuditReadRefusal::ACTION
        AuditReadRefusal.record!(principal, warehouse_id, owner_id)
      else
        ReadRefusal.record!(principal, warehouse_id, owner_id, action: refusal)
      end
      false
    end
  end
end
