module BusinessEngine
  # 창고·화주·상품의 가용재고 제어행을 연다 (MST-01, ADR-DEV-034). 새 상품을 입고하려면 이 행이 있어야 한다.
  # 없을 때 예약 0으로 한 행을 넣는 일만 한다. 이미 있으면 그대로 두며 수량을 바꾸거나 지우지 않는다.
  module StockControl
    # 상품 등록과 함께 저장되거나 함께 취소되도록 호출자의 트랜잭션 안에서만 실행한다. 새로 열었으면 true.
    def self.open!(warehouse_id:, owner_id:, product_id:)
      raise Error, "TRANSACTION_REQUIRED" unless ActiveRecord::Base.connection.transaction_open?

      key = {warehouse_id: warehouse_id, owner_id: owner_id, product_id: product_id}
      return false if StockAvailCtrl.exists?(key)

      StockAvailCtrl.create!(**key, unalloc_reserved_qty: 0)
      true
    end
  end
end
