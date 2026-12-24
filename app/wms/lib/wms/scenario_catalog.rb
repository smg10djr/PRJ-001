require "digest"

module Wms
  # SCN-01: 엔진이 실행하는 시나리오 정의(app/prj001/config)를 화면용으로 읽는다. 읽기 전용이며 DB를 쓰지 않는다.
  # 단계·입력·결과는 엔진과 같은 검사(승인 해시, 구조)를 거친 정의 파일에서 온다. 여기에는 한국어 이름과 설명만 둔다.
  # 파일 이름은 아래 고정 목록의 코드로만 만든다. 요청 값을 경로에 넣지 않는다.
  module ScenarioCatalog
    Definition = Data.define(:code, :name, :group, :summary, :type, :version, :steps, :inputs, :results, :source, :error)
    # receives, 결과 항목: { name:, code:, from: }. from 은 값이 온 곳이다.
    Step = Data.define(:id, :action, :name, :kind, :about, :receives, :returns, :per_line)

    GROUPS = {
      "반입" => {
        "INBOUND_REGISTER" => ["반입예정 등록", "구매로 들어올 상품과 수량을 예정 문서로 등록합니다."],
        "TRANSFER_PLAN_REGISTER" => ["이동 반입예정 등록", "다른 창고에서 옮겨 올 상품과 수량을 예정 문서로 등록합니다."],
        "INBOUND_REVISE" => ["반입예정 수정", "아직 도착하지 않은 예정 줄의 수량을 고칩니다."],
        "ARRIVAL_REGISTER" => ["상품도착 등록", "입고장에 도착한 상품과 수량을 등록합니다. 아직 보유 재고는 늘지 않습니다."],
        "INSPECTION_REGISTER" => ["검수 등록", "도착한 상품의 합격 수량과 불합격 수량을 등록합니다."],
        "RECEIPT_CONFIRM" => ["반입확정", "검수에 합격한 수량을 인수해 보유 재고로 올립니다. 문서에 줄이 여럿이면 줄마다 아래 단계를 실행하고 반입 문서는 하나만 만듭니다."],
        "CUSTODY_RETURN" => ["미인수 반송", "불합격한 상품을 인수하지 않고 돌려보냅니다."]
      },
      "적치" => {
        "PUTAWAY_TASK_CREATE" => ["적치지시 만들기", "입고장의 재고를 어느 보관 위치로 옮길지 지시합니다."],
        "PUTAWAY_EXECUTE" => ["적치 실행", "지시한 재고를 입고장에서 보관 위치로 옮깁니다. 나누어 옮길 수 있습니다."]
      },
      "출고" => {
        "OUTBOUND_REGISTER" => ["출고지시 등록", "납품처로 내보낼 상품과 수량을 등록합니다."],
        "STOCK_RESERVE" => ["재고 예약", "출고할 수량을 가용 재고에서 먼저 확보합니다. 어느 구획에서 꺼낼지는 아직 정하지 않습니다."],
        "STOCK_ALLOCATE" => ["구획 할당", "예약한 수량을 실제로 꺼낼 보관 구획에 배정합니다."],
        "PICK_TASK_CREATE" => ["피킹지시 만들기", "할당한 재고를 출고 준비 위치로 옮기도록 지시합니다."],
        "PICK_EXECUTE" => ["피킹 실행", "보관 구획의 재고를 출고 준비 위치로 옮깁니다. 나누어 피킹할 수 있습니다."],
        "OUTBOUND_CHECK" => ["출고 검수", "피킹한 상품의 합격 수량과 불합격 수량을 등록합니다."],
        "SHIP_CONFIRM" => ["출고 확정", "검수에 합격한 수량을 내보내고 보유 재고에서 뺍니다."]
      },
      "보류" => {
        "STOCK_HOLD" => ["재고 보류", "보관 중인 자유 재고를 출고에 쓰지 못하게 묶습니다. 보유 수량은 그대로입니다."],
        "RELEASE_HOLD" => ["보류 해제", "묶어 둔 재고를 다시 쓸 수 있게 풉니다."]
      },
      "예외 처리" => {
        "PICK_SHORTAGE" => ["피킹 부족 신고", "지시한 만큼 재고가 없을 때 모자란 수량을 신고합니다."],
        "SHORTAGE_COUNT" => ["실사 확정", "승인된 실사 수량으로 장부를 맞추고 부족 보류를 풉니다."],
        "PICK_RETURN" => ["피킹 되돌림", "출고 준비 위치의 재고를 보관 구획으로 되돌립니다."],
        "OUTBOUND_CANCEL" => ["주문 취소", "아직 출고하지 않은 수량을 취소하고 예약과 할당을 풉니다."],
        "PICK_TASK_CANCEL" => ["피킹지시 취소", "아직 피킹하지 않은 지시 수량을 취소합니다. 할당은 그대로 남습니다."],
        "STOCK_DEALLOCATE" => ["할당 해제", "구획에 배정한 수량을 풀어 예약 상태로 되돌립니다."],
        "STOCK_UNRESERVE" => ["예약 해제", "아직 할당하지 않은 예약 수량을 풉니다."],
        "CHECK_DISPOSE" => ["검수 불합격 처분", "출고 검수에서 불합격한 수량을 정상, 손상, 오피킹, 분실 중 하나로 처리합니다."],
        "SHORTAGE_ASSIGN" => ["부족 담당자 지정", "해결되지 않은 부족 건을 조사할 담당자를 정합니다."]
      }
    }.freeze
    # 기본 흐름: 반입예정부터 출고 확정까지(EX-007 순서).
    MAIN_FLOW = %w[INBOUND_REGISTER ARRIVAL_REGISTER INSPECTION_REGISTER RECEIPT_CONFIRM PUTAWAY_TASK_CREATE PUTAWAY_EXECUTE
                   OUTBOUND_REGISTER STOCK_RESERVE STOCK_ALLOCATE PICK_TASK_CREATE PICK_EXECUTE OUTBOUND_CHECK SHIP_CONFIRM].freeze

    # Action => [이름, 종류, 하는 일]. 종류: check 확인만, record 전표·이력 기록, stock 수량(보유·할당·예약·보류) 변경.
    ACTIONS = {
      "CHECK_RECEIPT" => ["인수 조건 확인", :check, "유효한 검수인지, 합격 수량과 입고장에 남은 수량을 넘지 않는지 확인합니다."],
      "CHECK_TASK" => ["적치 조건 확인", :check, "진행 중인 지시인지, 지시 수량과 옮길 수 있는 자유 재고를 넘지 않는지 확인합니다."],
      "CHECK_RESERVE" => ["예약 조건 확인", :check, "출고지시 수량과 가용 재고를 넘지 않는지 확인합니다."],
      "CHECK_ALLOCATE" => ["할당 조건 확인", :check, "예약 수량이 남아 있는지, 보관 구획에 자유 재고가 충분한지 확인합니다."],
      "CHECK_PICK" => ["피킹 조건 확인", :check, "진행 중인 지시인지, 지시 수량과 할당 수량을 넘지 않는지 확인합니다."],
      "CHECK_SHIP" => ["출고 조건 확인", :check, "피킹을 마친 재고인지, 검수 합격 수량이 충분한지 확인합니다."],
      "CREATE_EVENT" => ["업무 사건 기록", :record, "이번 처리를 사건 한 건으로 남깁니다. 뒤의 원장 기록이 이 사건에 연결됩니다."],
      "CREATE_RECEIPT" => ["반입 문서 만들기", :record, "반입 문서의 머리글을 만듭니다."],
      "CREATE_RECEIPT_LINE" => ["반입 줄 만들기", :record, "인수한 수량을 반입 문서의 줄로 남깁니다."],
      "ACCEPT_CUSTODY" => ["인수 처리", :record, "입고장에 맡아 둔 수량에서 인수한 만큼 뺍니다."],
      "POST_STOCK" => ["보유 재고 늘리기", :stock, "통합원장에 기록하고 입고장 구획의 보유 수량을 늘립니다."],
      "TRANSFER_STOCK" => ["재고 옮기기", :stock, "출발 구획에서 빼고 도착 구획에 더합니다. 원장에는 두 줄이 남습니다."],
      "ADVANCE_TASK" => ["지시 진행 갱신", :record, "지시의 완료 수량을 늘리고, 모두 끝났으면 완료로 바꿉니다."],
      "RESERVE_STOCK" => ["예약 수량 확보", :stock, "예약 수량을 늘려 가용 재고를 줄입니다. 보유 수량은 그대로입니다."],
      "ALLOCATE_STOCK" => ["구획에 배정", :stock, "예약 수량을 줄이고 그만큼 구획의 할당 수량을 늘립니다."],
      "PICK_STOCK" => ["피킹 재고 옮기기", :stock, "보유 수량과 할당을 함께 출고 준비 구획으로 옮깁니다."],
      "CREATE_SHIPMENT" => ["출고 전표 만들기", :record, "출고 전표의 머리글과 줄을 만듭니다."],
      "USE_CHECKS" => ["검수 합격분 사용", :record, "이번 출고에 쓴 검수별 합격 수량을 기록합니다."],
      "SHIP_STOCK" => ["출고 재고 빼기", :stock, "보유 수량과 할당을 줄이고 출고지시의 출고 수량을 늘립니다."],
      "HOLD_STOCK" => ["보류 걸기", :stock, "자유 재고 안에서 보류를 만듭니다. 그만큼 가용 재고가 줄어듭니다."],
      "RELEASE_HOLD" => ["보류 해제 조건 확인", :check, "이미 해제한 보류가 아닌지, 실사가 필요한 부족 보류가 아닌지 확인합니다."],
      "RECORD_HOLD_EVENT" => ["보류 사건 기록", :record, "보류나 해제를 사건으로 남깁니다. 해제이면 이때 보류가 풀립니다. 원장 줄은 생기지 않습니다."],
      "APPLY_PICK_SHORTAGE" => ["부족 처리", :stock, "남은 지시를 취소하고 부족분을 보류로 묶습니다. 다른 구획에 재고가 충분하면 다시 할당합니다."],
      "APPLY_SHORTAGE_COUNT" => ["실사 수량 반영", :stock, "승인된 실사 증빙을 확인해 한 번만 쓰고, 부족 보류를 푼 뒤 모자란 만큼 보유 수량을 줄입니다."],
      "APPLY_PICK_RETURN" => ["보관 구획으로 되돌리기", :stock, "보유 수량과 할당을 보관 구획으로 옮기고 해당 검수 합격분을 무효로 합니다."],
      "APPLY_OUTBOUND_CANCEL" => ["취소 수량 반영", :stock, "예약하지 않은 수량, 예약, 할당 순서로 풀고 출고지시의 취소 수량을 늘립니다."],
      "APPLY_PICK_TASK_CANCEL" => ["지시 수량 취소", :record, "피킹지시 줄의 남은 수량을 취소합니다."],
      "APPLY_DEALLOCATE" => ["할당 풀기", :stock, "구획의 할당 수량을 줄이고 예약 수량을 늘립니다. 남은 피킹지시가 있으면 거절합니다."],
      "APPLY_UNRESERVE" => ["예약 풀기", :stock, "예약 수량을 줄여 가용 재고로 돌립니다."],
      "APPLY_CHECK_DISPOSE" => ["처분 반영", :stock, "정상이면 불합격 수량만 줄입니다. 손상과 오피킹은 다른 구획으로 옮기고, 분실은 승인된 실사 증빙으로 보유 수량을 줄입니다."],
      "APPLY_SHORTAGE_ASSIGN" => ["담당자 기록", :record, "부족 건의 이력에 담당자를 남깁니다."],
      "CREATE_RECORD" => ["문서 기록", :record, "값을 검사한 뒤 새 행을 만듭니다."],
      "UPDATE_RECORD" => ["문서 수정", :record, "개정 번호가 그대로일 때만 고치고 개정 번호를 1 올립니다."],
      "REGISTER_CUSTODY" => ["입고장 보관 기록", :record, "도착 수량을 입고장에서 맡아 둔 수량으로 기록합니다."],
      "RETURN_REJECTED" => ["불합격분 반송 기록", :record, "아직 돌려보내지 않은 불합격 수량 안에서 반송을 기록하고 맡아 둔 수량을 줄입니다."]
    }.freeze
    # 전표 시나리오가 행을 만드는 대상.
    TARGETS = {
      "inbound_order" => "반입예정 문서", "inbound_line" => "반입예정 줄", "arrival" => "도착 문서", "arrival_line" => "도착 줄", "inspection" => "검수",
      "warehouse_task" => "작업지시 문서", "putaway_line" => "적치지시 줄", "pick_line" => "피킹지시 줄",
      "outbound_order" => "출고지시 문서", "outbound_line" => "출고지시 줄", "outbound_check" => "출고 검수"
    }.freeze
    FIELDS = {
      "request_key" => "요청 키", "source_id" => "전표 번호", "effective_date" => "적용일", "command_id" => "명령 번호", "event_id" => "사건 번호",
      "warehouse_id" => "창고", "owner_id" => "화주", "product_id" => "상품", "lot_id" => "LOT", "doc_no" => "문서 번호", "task_no" => "지시 번호",
      "ext_order_no" => "출고지시 번호", "split_no" => "분할 번호", "ship_to_party_id" => "납품처", "source_party_id" => "공급처", "assigned_user_id" => "담당자",
      "assignee_id" => "담당자", "line_no" => "줄 순번", "line_ids" => "만든 줄 번호", "business_day" => "업무일", "status" => "상태",
      "inbound_id" => "반입예정", "inbound_line_id" => "반입예정 줄", "inbound_type" => "예정 종류", "plan_base_qty" => "예정 수량", "revision_no" => "개정 번호",
      "arrival_id" => "도착", "arrival_line_id" => "도착 줄", "actual_product_id" => "도착 상품", "arrived_base_qty" => "도착 수량", "dock_location_id" => "입고장 위치",
      "inspection_id" => "검수", "portion_no" => "검수 회차", "pass_qty" => "합격 수량", "fail_qty" => "불합격 수량", "return_qty" => "반송·되돌림 수량",
      "receipt_id" => "반입 문서", "receipt_line_id" => "반입 줄", "confirmed_qty" => "인수 수량", "task_id" => "지시 문서", "task_type" => "지시 종류", "task_line_id" => "지시 줄",
      "from_slice_id" => "출발 구획", "to_location_id" => "도착 위치", "slice_id" => "구획", "move_qty" => "옮길 수량", "request_qty" => "지시 수량",
      "outbound_id" => "출고지시", "outbound_line_id" => "출고 줄", "source_system" => "원천 시스템", "commitment_id" => "예약·할당 번호", "reserve_qty" => "예약 수량",
      "allocate_qty" => "할당 수량", "pick_qty" => "피킹 수량", "ship_qty" => "출고 수량", "shipment_id" => "출고 전표", "hold_id" => "보류", "hold_reason" => "보류 사유",
      "hold_qty" => "보류 수량", "case_id" => "부족 건", "short_qty" => "부족 수량", "evidence_id" => "실사 증빙", "counted_qty" => "센 수량", "cancel_qty" => "취소 수량",
      "release_qty" => "해제 수량", "check_id" => "출고 검수", "disposition" => "처분 종류", "dispose_qty" => "처분 수량", "qty" => "수량"
    }.freeze

    CODES = GROUPS.values.flat_map(&:keys).freeze
    UNREADABLE = "UNREADABLE".freeze

    module_function

    def all = CODES.map { |code| find(code) }

    # 고정 목록에 없는 코드는 nil. 정의가 승인본과 다르거나 읽을 수 없으면 error 에 사유 코드를 담고 단계는 비운다.
    def find(code)
      group, entries = GROUPS.find { |_name, items| items.key?(code) }
      return nil unless group

      name, summary = entries.fetch(code)
      type = BusinessEngine::Documents::MANIFEST.key?(code) ? :document : :stock
      base = { code: code, name: name, group: group, summary: summary, type: type }
      begin
        content = type == :document ? document(code) : stock(code)
        Definition.new(**base, **content, error: nil)
      rescue BusinessEngine::Error => e
        Definition.new(**base, version: nil, steps: [], inputs: [], results: [], source: nil, error: e.message)
      rescue SystemCallError, Psych::Exception, JSON::ParserError
        Definition.new(**base, version: nil, steps: [], inputs: [], results: [], source: nil, error: UNREADABLE)
      end
    end

    # 이 시나리오를 실행하는 화면 { name:, path: }. 없으면 nil.
    def screen(code)
      found = MenuFinder::SCREENS.find { |item| item[:path] != "/ui/proposals" && item[:actions].any? { |action| action.split(":").first == code } }
      found&.slice(:name, :path)
    end

    # 실행 권한을 주는 역할. 검수 불합격 처분은 종류별로 권한이 나뉘어 있다("CHECK_DISPOSE:MISSING").
    def roles(code)
      Roles::MAP.select { |_role, actions| actions.any? { |action| action.split(":").first == code } }.keys
    end

    # 역할마다 시나리오의 일부에만 효력이 있을 때 붙이는 설명.
    ROLE_NOTES = { "CHECK_DISPOSE" => "분실은 LOSS_EXECUTOR, 나머지 처분은 EXCEPTION_MANAGER" }.freeze

    # 같은 Action 을 쓰는 다른 재고 시나리오. 사건 기록은 보류를 뺀 모든 재고 시나리오가 쓰므로 보여 주지 않는다.
    def sharing(action, except:)
      return [] if action == "CREATE_EVENT"

      BusinessEngine::Plan::FLOWS.select { |code, flow| code != except && flow[2].include?(action) }.keys.sort_by { |code| CODES.index(code) }
    end

    def label(code) = GROUPS.each_value { |items| return items[code].first if items.key?(code) } && code
    def field(name) = FIELDS.fetch(name, name)

    def stock(code)
      plan = BusinessEngine::Plan.load(code)
      order = plan["steps"].each_with_index.to_h { |step, index| [step["id"], index + 1] }
      steps = plan["steps"].map do |step|
        returns = BusinessEngine::Plan::ACTIONS.fetch(step["action"]).last
        build_step(step["action"], id: step["id"], receives: ports(step["bind"], order), returns: returns)
      end
      { version: plan["version"], steps: steps, inputs: plan["inputs"].map { |name| input(name) }, results: ports(plan["result"], order), source: source("scenarios", code) }
    end

    # 전표 정의는 엔진의 Documents#run 과 같은 순서로 확인한다: 승인 해시, 구조.
    def document(code)
      raw = source("documents", code)
      raise BusinessEngine::Error, "UNAPPROVED" unless Digest::SHA256.hexdigest(raw) == BusinessEngine::Documents::MANIFEST.fetch(code)

      plan = BusinessEngine::Documents.compile(code, YAML.safe_load(raw, aliases: false))
      head, _line, extra, line_fields = BusinessEngine::Documents::PROFILES.fetch(plan["profile"])
      header_key = BusinessEngine::Documents::CATALOG.fetch(head).first.primary_key if head
      steps = [plan["header"]].compact.map { |step| document_step(step, returns: [header_key], per_line: false) }
      steps += plan["each"].map { |step| document_step(step, returns: [], per_line: true) }
      optional = { "plan" => %w[effective_date source_party_id], "outbound" => %w[effective_date] }.fetch(plan["profile"], [])
      inputs = (%w[request_key warehouse_id owner_id] + extra).map { |name| input(name) } +
               optional.map { |name| input(name).merge(note: "선택") } + line_fields.map { |name| input(name).merge(note: "줄마다") }
      results = ["business_day", header_key, "line_ids"].compact.map { |name| input(name) }
      { version: plan["version"], steps: steps, inputs: inputs, results: results, source: raw }
    end

    def document_step(step, returns:, per_line:)
      target = TARGETS[step["target"]]
      name = { "CREATE_RECORD" => "#{target} 만들기", "UPDATE_RECORD" => "#{target} 고치기" }[step["action"]]
      refs = (step["fields"] || {}).merge(step.slice("key", "expected_revision").to_h { |_part, ref| [ref.split(".").last, ref] })
      build_step(step["action"], id: step["target"], receives: ports(refs, {}), returns: returns, name: name, per_line: per_line)
    end

    def build_step(action, id:, receives:, returns:, name: nil, per_line: false)
      label, kind, about = ACTIONS.fetch(action)
      Step.new(id: id, action: action, name: name || label, kind: kind, about: about, receives: receives, returns: returns.map { |item| input(item) }, per_line: per_line)
    end

    def input(name) = { name: field(name), code: name }

    def ports(map, order)
      map.map do |port, ref|
        origin, name = ref.split(".", 2)
        from = { "input" => "입력", "item" => "줄 입력", "system" => "서버", "header" => "앞에서 만든 문서" }.fetch(origin) { "#{order.fetch(origin)}단계 결과" }
        # 수량은 단계 안에서 모두 qty 라서 원래 입력의 이름을 보여 준다.
        { name: field(port == "qty" ? name : port), code: port, from: from, ref: ref }
      end
    end

    # 줄바꿈은 엔진과 같이 LF 로 통일한다.
    def source(folder, code)
      File.binread(File.join(BusinessEngine::Documents::ROOT, folder, "#{code.downcase}.yml")).gsub("\r\n", "\n").force_encoding(Encoding::UTF_8)
    end

    private_class_method :stock, :document, :document_step, :build_step, :input, :ports, :source
  end
end
