module Ui
  # 업무일 열기·마감 화면 (ADR-DEV-026). 규칙과 권한은 엔진과 정책이 판정하고, 여기서는 폼을 읽고 결과를 보여 준다 (E1~E4).
  # 담당 역할이 없는 사용자에게는 현재 업무일만 보여 준다. 남은 작업의 건수는 모든 화주의 합이기 때문이다.
  class BusinessDayController < BaseController
    MESSAGES = Ui::InboundController::MESSAGES.merge(
      "DENIED" => "업무일 담당 역할이 모든 창고·화주에 있어야 합니다.",
      "DAY_CHANGED" => "그사이 업무일이 바뀌었습니다. 화면의 현재 업무일을 확인하고 다시 하세요.",
      "DAY_FUTURE" => "아직 오지 않은 날은 마감할 수 없습니다.", "DAY_ORDER" => "이미 있는 날입니다. 마지막 날 다음 날부터 열 수 있습니다.",
      "DAY_RANGE" => "오늘이나 현재 업무일의 31일 뒤까지, 한 번에 62일까지만 열 수 있습니다.", "OPEN_WORK" => "끝나지 않은 작업이 있거나 확인한 뒤 늘었습니다. 건수를 다시 확인하고 확인란에 표시하세요.",
      "STOCK_MISMATCH" => "재고와 원장이 맞지 않아 마감할 수 없습니다. 관리자에게 알려 주세요."
    ).freeze
    WORK = { "inbound" => "검수나 입고 확정이 남은 도착 줄", "dock" => "적치가 남은 입고장 구획", "outbound" => "예약 뒤 출고 확정이 남은 출고 줄" }.freeze
    RECENT = 10

    rescue_from BusinessEngine::Error, ActiveRecord::ActiveRecordError, with: :command_failed

    def self.work_text(work) = work.map { |kind, count| "#{WORK.fetch(kind)} #{count}건" }.join(", ")

    def show = load_page

    def close_day
      result = Wms::EngineGateway.day_close({ "request_key" => params[:request_key].to_s, "expected_day" => params[:expected_day].to_s,
                                              "confirm_open_work" => confirmed_count }, principal: principal)
      left = result["open_work"].select { |_kind, count| count.positive? }
      done "#{result['closed_day']} 업무일을 마감했습니다. 현재 업무일은 #{result['current_day']}입니다." \
           "#{" 다음 업무일로 넘어간 작업: #{self.class.work_text(left)}." if left.any?}"
    end

    def close_month
      db = Wms::Sql.conn
      return head :not_found unless BusinessEngine::QuantityClose.enabled?(db)

      last = parse_month(params[:month])&.end_of_month
      return head :bad_request unless last

      Wms::MonthClose.call(principal.user_id, last)
      flash[:day_notice] = "#{last.strftime('%Y-%m')} 월 수량을 확정했습니다."
      redirect_to ui_business_day_path(month: params[:month]), status: :see_other
    end

    def open_days
      result = Wms::EngineGateway.day_open({ "request_key" => params[:request_key].to_s, "open_until" => params[:open_until].to_s.strip }, principal: principal)
      done "#{result['opened_from']}부터 #{result['opened_until']}까지 열었습니다."
    end

    private

    def done(message)
      flash[:day_notice] = message
      redirect_to ui_business_day_path, status: :see_other
    end

    def command_failed(error)
      failure = Wms::ErrorMapper.call(error)
      Rails.logger.error("[wms] #{error.class} (cause: #{error.cause.class})") if failure.status >= 500
      fallback = failure.status >= 500 ? "서버 오류로 처리하지 못했습니다. 관리자에게 알려 주세요." : "업무 규칙에 맞지 않아 거절됐습니다."
      @error = { step: action_name, code: failure.code, message: MESSAGES.fetch(failure.code, fallback) }
      load_page
      render :show, status: failure.status
    end

    def parse_month(value)
      Date.iso8601("#{value}-01") if /\A[1-9]\d{3}-(0[1-9]|1[012])\z/.match?(value.to_s)
    end

    def read_quantities
      @quantities, @balances = Wms::QuantityReport.read(@month)
    rescue BusinessEngine::Error
      @quantities = nil
    end

    def load_page
      @today = BusinessEngine::BusinessDays.current_day
      @manager = %w[DAY_OPEN DAY_CLOSE].all? { |action| Wms::Grants.every_pair?(principal.user_id, action) }
      return unless @manager

      @month = parse_month(params[:month]) || Date.parse(@today || Date.current.iso8601).beginning_of_month
      read_quantities
      @work = BusinessEngine::BusinessDays.open_work.select { |_kind, count| count.positive? }
      @days = Wms::Sql.all("SELECT business_day, status FROM be_period ORDER BY business_day DESC LIMIT ?", RECENT)
                      .map { |row| { day: row[:business_day].to_s, status: row[:status] == "OPEN" ? "열림" : "마감" } }
    end

    # 확인란의 값은 화면에 보인 남은 작업의 합계다. 표시하지 않았으면 0.
    def confirmed_count = /\A\d{1,9}\z/.match?(params[:confirm_open_work].to_s) ? params[:confirm_open_work].to_i : 0

    # E3: 거절된 폼은 같은 요청 키를 유지한다. 업무일이 바뀌었으면 화면의 날짜도 바뀌어 다른 요청이므로 새 키를 준다.
    def key_for(step)
      keep = @error && @error[:step] == step && %w[DAY_CHANGED REQUEST_CONFLICT].exclude?(@error[:code])
      keep ? params[:request_key].to_s : SecureRandom.uuid
    end
    helper_method :key_for
  end
end
