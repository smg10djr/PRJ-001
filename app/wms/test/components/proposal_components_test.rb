require "test_helper"
require "view_component/test_helpers"
require "rails-dom-testing"

# LLM-02 components without a database.
class ProposalComponentsTest < ActiveSupport::TestCase
  include ViewComponent::TestHelpers
  include Rails::Dom::Testing::Assertions

  def document_root_element = Nokogiri::HTML5.parse(rendered_content)

  test "every state has its own text; an unknown one is an error, not a blank" do
    texts = [["PENDING", nil], ["CONFIRMED", nil], %w[CANCELLED USER_CANCEL], %w[CANCELLED BASIS_CHANGED], %w[CANCELLED INSTANCE_ENDED], %w[EXPIRED TTL]].map do |status, reason|
      render_inline(ProposalStatusComponent.new(status: status, reason: reason))
      assert_select "[data-proposal-status=#{status}]", 1
      document_root_element.text.strip
    end
    assert_equal 6, texts.uniq.size
    assert_raises(KeyError) { ProposalStatusComponent.new(status: "CANCELLED", reason: nil) }
  end

  test "a table cell is a link only when its column names one and the row has a path; the text is escaped" do
    render_inline(ResultTableComponent.new(caption: "c", rows: [{ a: "<b>1</b>", p: "/x" }, { a: "2", p: nil }], columns: [{ key: :a, label: "A", link: :p }]))
    assert_select "a[href='/x']", "<b>1</b>"
    assert_select "a", 1
    assert_select "b", 0
  end
end
