# Count of the shown page and the link to the next one. `next_path` is nil on the last page. The link keeps the
# conditions of the query and only moves the cursor (before_id), the same cursor the JSON API uses.
class PagerComponent < ApplicationComponent
  def initialize(count:, next_path:)
    super()
    @count = count
    @next_path = next_path
  end

  attr_reader :count, :next_path
end
