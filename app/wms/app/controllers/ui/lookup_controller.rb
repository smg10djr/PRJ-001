module Ui
  # UI-LOOKUP-01: rows of the common lookup window (product, party) as code and name. Read only. The same permission rule as the
  # master data screen: STOCK_READ on the pair; the products of another warehouse are for those who may register them here.
  class LookupController < BaseController
    ACTIONS = { "products" => "STOCK_READ", "parties" => "STOCK_READ", "elsewhere" => Wms::MasterAdmin::ACTION }.freeze

    def show
      action = ACTIONS[params[:kind]] or return head(:bad_request)
      query = Wms::ReadParams.masters(request.query_parameters.slice("warehouse_id", "owner_id", "q").compact_blank)
      pair = query.slice(:warehouse_id, :owner_id)
      if Wms::ReadAccess.allowed?(principal, *pair.values, actions: [action], refusal: action)
        @rows, @more = Wms::MasterQuery.lookup(params[:kind].to_sym, **pair, q: query[:q], stopped: params[:stopped] == "1")
      else
        response.status = 403
      end
      render layout: false
    rescue Wms::ReadParams::Invalid
      head :bad_request
    end
  end
end
