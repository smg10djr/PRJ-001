module Ui
  # UI-DESIGN-01: rows of the search window: screens of the menu and, with STOCK_READ on the pair, documents and stock.
  # Read only; without the permission only the screens are searched (nothing to refuse, so no audit row).
  class SearchController < BaseController
    MAX_LENGTH = 40

    def show
      text = params[:q].to_s.strip.first(MAX_LENGTH)
      screens = nav_links.flat_map do |label, path|
        links = if path == ui_system_path
          next [] unless system_admin?

          Wms::SystemAdmin::PAGES.map { |key, title| ["#{label} · #{title}", ui_system_path(key)] }
        else
          [[label, path]]
        end
        links.filter_map do |title, url|
          { title: title, path: url, icon: UserBarComponent.icon_for(path) } if title.downcase.include?(text.downcase)
        end
      end
      @groups = [["화면", screens]]
      @groups += documents(text) if text.present? && Wms::Grants.open_for(principal.user_id, *STATUS_PAIR.values, "STOCK_READ").any?
      @groups.each { |_, rows| rows.select! { |row| system_catalog.accessible?(row[:path].split("?").first) } }
      render layout: false
    end

    private

    def documents(text)
      found = Wms::ScreenSearch.call(text, **STATUS_PAIR)
      [["출고", found[:outbound].map { |r| r.slice(:title, :text).merge(path: ui_outbound_path, icon: "truck") }],
       ["반입", found[:inbound].map { |r| r.slice(:title, :text).merge(path: ui_inbound_path, icon: "package-open") }],
       ["재고", found[:stock].map do |r|
         { title: r[:title], text: "#{r[:text]}, 보유 #{Wms::Qty.short(r[:on_hand_qty])}", icon: "boxes",
           path: ui_stock_path(STATUS_PAIR.merge(line: r[:slice_id])) }
       end]]
    end
  end
end
