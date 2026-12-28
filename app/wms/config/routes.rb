Rails.application.routes.draw do
  get "up" => "rails/health#show", as: :rails_health_check

  # P09-04 stage 2: browser screens. Every /ui path answers 404 unless the dev login is on and the request is local.
  namespace :ui do
    get "system/:page/mine", to: "system#mine", as: :my_system
    get "system(/:page)", to: "system#show", as: :system
    post "system/:page", to: "system#update"
    get "login", to: "sessions#new"
    post "login", to: "sessions#create"
    post "logout", to: "sessions#destroy"
    # Read screens (S1~S3). Same query parameters as the matching JSON paths.
    get "stock", to: "stock#show"
    post "stock/hold", to: "stock#hold", as: :stock_hold # STOCK_HOLD, from the panel of a slice (UI-DESIGN-07)
    get "count-evidences", to: "count_evidences#index"
    get "audit-events", to: "audit_events#index"
    # MD-01: master data the user may read (STOCK_READ). MST-01 (ADR-DEV-034): MASTER_WRITE registers and changes it, one fixed path per operation.
    get "masters", to: "masters#index"
    %w[products parties locations].each do |kind|
      get "masters/#{kind}", to: "masters#list", kind: kind
      post "masters/#{kind}", to: "masters#create", kind: kind, as: :"masters_#{kind}_create"
      post "masters/#{kind}/edit", to: "masters#edit", kind: kind, as: :"masters_#{kind}_edit"
      post "masters/#{kind}/state", to: "masters#state", kind: kind, as: :"masters_#{kind}_state"
    end
    post "masters/products/lot", to: "masters#lot", kind: "products", as: :masters_lot
    post "masters/products/use", to: "masters#use_here", kind: "products", as: :masters_use
    # MVP S1 (ADR-DEV-024 M2): inbound command screen. One fixed path per engine command.
    get "inbound", to: "inbound#show"
    post "inbound/plan", to: "inbound#plan", as: :inbound_plan                       # INBOUND_REGISTER
    post "inbound/arrival", to: "inbound#arrival", as: :inbound_arrival              # ARRIVAL_REGISTER
    post "inbound/inspection", to: "inbound#inspection", as: :inbound_inspection     # INSPECTION_REGISTER
    post "inbound/receipt", to: "inbound#receipt", as: :inbound_receipt              # RECEIPT_CONFIRM
    post "inbound/return", to: "inbound#custody_return", as: :inbound_custody_return # CUSTODY_RETURN
    post "inbound/transfer-plan", to: "inbound#transfer_plan", as: :inbound_transfer_plan # TRANSFER_PLAN_REGISTER (ADR-DEV-030)
    post "inbound/revise", to: "inbound#revise", as: :inbound_revise                 # INBOUND_REVISE
    # MVP S2: putaway screen. One fixed path per engine command.
    get "putaway", to: "putaway#show"
    post "putaway/task", to: "putaway#task", as: :putaway_task              # PUTAWAY_TASK_CREATE
    post "putaway/execute", to: "putaway#execute", as: :putaway_execute     # PUTAWAY_EXECUTE
    # MVP S3: outbound screen. One fixed path per engine command.
    get "outbound", to: "outbound#show"
    post "outbound/order", to: "outbound#order", as: :outbound_order               # OUTBOUND_REGISTER
    post "outbound/reserve", to: "outbound#reserve", as: :outbound_reserve         # STOCK_RESERVE
    post "outbound/allocate", to: "outbound#allocate", as: :outbound_allocate      # STOCK_ALLOCATE
    post "outbound/pick-task", to: "outbound#pick_task", as: :outbound_pick_task   # PICK_TASK_CREATE
    post "outbound/pick", to: "outbound#pick_execute", as: :outbound_pick_execute  # PICK_EXECUTE
    post "outbound/check", to: "outbound#check", as: :outbound_check              # OUTBOUND_CHECK
    post "outbound/ship", to: "outbound#ship", as: :outbound_ship                 # SHIP_CONFIRM
    # MVP S4: hold screen. One fixed path per engine command.
    get "holds", to: "holds#show"
    post "holds/hold", to: "holds#hold", as: :holds_hold          # STOCK_HOLD
    post "holds/release", to: "holds#release", as: :holds_release # RELEASE_HOLD
    # ADR-DEV-027: exception screen. One fixed path per command.
    get "exceptions", to: "exceptions#show"
    post "exceptions/shortage", to: "exceptions#shortage", as: :exceptions_shortage               # PICK_SHORTAGE
    post "exceptions/count", to: "exceptions#count_register", as: :exceptions_count_register      # EVIDENCE_REGISTER
    post "exceptions/count-approve", to: "exceptions#count_approve", as: :exceptions_count_approve # EVIDENCE_APPROVE
    post "exceptions/count-cancel", to: "exceptions#count_cancel", as: :exceptions_count_cancel   # EVIDENCE_CANCEL
    post "exceptions/count-confirm", to: "exceptions#count_confirm", as: :exceptions_count_confirm # SHORTAGE_COUNT
    post "exceptions/return", to: "exceptions#pick_return", as: :exceptions_pick_return           # PICK_RETURN
    post "exceptions/cancel", to: "exceptions#order_cancel", as: :exceptions_order_cancel         # OUTBOUND_CANCEL
    # ADR-DEV-030
    post "exceptions/task-cancel", to: "exceptions#task_cancel", as: :exceptions_task_cancel      # PICK_TASK_CANCEL
    post "exceptions/deallocate", to: "exceptions#deallocate", as: :exceptions_deallocate         # STOCK_DEALLOCATE
    post "exceptions/unreserve", to: "exceptions#unreserve", as: :exceptions_unreserve            # STOCK_UNRESERVE
    post "exceptions/dispose", to: "exceptions#dispose", as: :exceptions_dispose                  # CHECK_DISPOSE: PASS, DAMAGE, WRONG_PICK
    post "exceptions/loss-count", to: "exceptions#loss_register", as: :exceptions_loss_register   # EVIDENCE_REGISTER (MISSING)
    post "exceptions/loss-confirm", to: "exceptions#loss_confirm", as: :exceptions_loss_confirm   # CHECK_DISPOSE: MISSING
    post "exceptions/assign", to: "exceptions#assign", as: :exceptions_assign                     # SHORTAGE_ASSIGN
    # ADR-DEV-026: business day. One fixed path per engine command.
    get "business-day", to: "business_day#show"
    post "business-day/month", to: "business_day#close_month", as: :business_month_close
    post "business-day/open", to: "business_day#open_days", as: :business_day_open  # DAY_OPEN
    post "business-day/close", to: "business_day#close_day", as: :business_day_close # DAY_CLOSE
    # SCN-01: the approved scenario definitions of the engine. Read only.
    get "scenarios", to: "scenarios#index"
    get "scenarios/:id", to: "scenarios#show", as: :scenario
    # LLM-02: the user's own proposals. Reading changes nothing.
    get "proposals", to: "proposals#index"
    get "proposals/:id", to: "proposals#show", as: :proposal
    # LLM-01 (ADR-DEV-025): the proposer's own session confirms or cancels. POST only.
    post "proposals/:id/confirm", to: "proposals#confirm", as: :proposal_confirm # the command the server stored
    post "proposals/:id/cancel", to: "proposals#cancel", as: :proposal_cancel
    get "search", to: "search#show" # UI-DESIGN-01: rows of the search window. Read only.
    get "lookup", to: "lookup#show" # UI-LOOKUP-01: rows of the lookup window. Read only.
    root to: "home#show"
  end

  namespace :api do
    namespace :v1 do
      resources :receipts, only: :create # 반입확정 (RECEIPT_CONFIRM)
      # P09-02: four fixed document commands. The command name is fixed per path on the server (no dynamic route).
      post "inbound-orders", to: "inbound_orders#create"           # INBOUND_REGISTER
      post "arrivals", to: "arrivals#create"                       # ARRIVAL_REGISTER
      post "inbound-inspections", to: "inbound_inspections#create" # INSPECTION_REGISTER
      post "custody-returns", to: "custody_returns#create"         # CUSTODY_RETURN
      # P09-05 (ADR-DEV-031): putaway, outbound and hold commands, user mode only. One fixed path per engine command.
      post "putaway-tasks", to: "putaway_tasks#create"     # PUTAWAY_TASK_CREATE
      post "putaways", to: "putaways#create"               # PUTAWAY_EXECUTE
      post "outbound-orders", to: "outbound_orders#create" # OUTBOUND_REGISTER
      post "reservations", to: "reservations#create"       # STOCK_RESERVE
      post "allocations", to: "allocations#create"         # STOCK_ALLOCATE
      post "pick-tasks", to: "pick_tasks#create"           # PICK_TASK_CREATE
      post "picks", to: "picks#create"                     # PICK_EXECUTE
      post "outbound-checks", to: "outbound_checks#create" # OUTBOUND_CHECK
      post "shipments", to: "shipments#create"             # SHIP_CONFIRM
      post "stock-holds", to: "stock_holds#create"         # STOCK_HOLD
      post "hold-releases", to: "hold_releases#create"     # RELEASE_HOLD
      # P09-03: four fixed evidence paths (user mode only). No dynamic command route. The id segment accepts any
      # text without a slash so that a malformed id reaches the controller and answers 400 ID.
      post "count-evidences", to: "count_evidences#register"
      post "count-evidences/:id/approve", to: "count_evidences#approve", id: /[^\/]+/
      post "count-evidences/:id/cancel", to: "count_evidences#cancel", id: /[^\/]+/
      get "audit-events", to: "audit_events#index"
      # P09-04: three read paths (user mode only). The GET of count-evidences has its own controller.
      get "stock-availability", to: "stock_availability#show"
      get "stock-slices", to: "stock_slices#index"
      get "count-evidences", to: "count_evidence_list#index"
      # LLM-01 (ADR-DEV-025): proposals of the local MCP server. Nothing here runs an engine command.
      namespace :mcp do
        post "proposals/arrivals", to: "proposals#create_arrival" # proposes ARRIVAL_REGISTER
        # LLM-04: one fixed path per proposed command.
        post "proposals/inbound-orders", to: "proposals#create_inbound"  # proposes INBOUND_REGISTER
        post "proposals/inspections", to: "proposals#create_inspection"  # proposes INSPECTION_REGISTER
        post "proposals/receipts", to: "proposals#create_receipt"        # proposes RECEIPT_CONFIRM
        get "proposals/:id", to: "proposals#show"
        # LLM-03: read paths of the MCP tools. Each path has one fixed permission.
        get "work-brief", to: "reads#work_brief"
        get "stock-slices", to: "reads#stock_slices"             # STOCK_READ
        get "stock-availability", to: "reads#stock_availability" # STOCK_READ
        get "audit-events", to: "reads#audit_events"             # AUDIT_READ
        get "arrival-candidates", to: "reads#arrival_candidates" # ARRIVAL_REGISTER
        get "inbound-candidates", to: "reads#inbound_candidates"       # INBOUND_REGISTER
        get "inspection-candidates", to: "reads#inspection_candidates" # INSPECTION_REGISTER
        get "receipt-candidates", to: "reads#receipt_candidates"       # RECEIPT_CONFIRM
        get "ontology-map", to: "reads#ontology_map"             # STOCK_READ on any pair (ONT-06)
        get "ontology-query", to: "reads#ontology_query"         # STOCK_READ on any pair, only those pairs are read
        get "menus", to: "reads#menus"                           # any permission of the screen
      end
    end
  end
end
