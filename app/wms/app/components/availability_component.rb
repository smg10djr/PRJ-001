# Availability of one product (S1). `availability` is the result of Wms::StockQuery.availability or nil when the
# (warehouse, owner, product) has no control row. A negative value is shown as it is (reserved more than supplied).
class AvailabilityComponent < ApplicationComponent
  def initialize(availability:, product_id:, name: nil)
    super()
    @availability = availability
    @product_id = product_id
    @name = name
  end

  attr_reader :availability, :product_id, :name

  def negative? = availability && availability[:available_qty].start_with?("-")
end
