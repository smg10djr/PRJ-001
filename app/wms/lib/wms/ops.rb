module Wms
  # D18/D19. AUTH_AUDIT 와 분리된 운영 로그 및 알람 채널.
  # 업무 거절(business rejection)과 시스템 장애(system fault)는 여기에 기록되며 DENIED 감사 행이 되지 않는다.
  # 고정된 코드, 클래스 이름, id 만 기록한다: 토큰, 요청 본문, 예외 메시지, 개인정보는 기록하지 않는다.
  # 각 이벤트는 ActiveSupport::Notifications (wms.business_rejection, wms.system_fault, wms.alarm) 로도
  # 발행되므로, 운영 훅이나 테스트가 구독할 수 있다.
  module Ops
    # 동작/사유 코드로 허용되는 형식: 대문자, 숫자, 밑줄, 콜론 (최대 60자).
    CODE = /\A[A-Z0-9_:]{1,60}\z/
    # id 와 클래스 이름으로 허용되는 형식: 영문자, 숫자와 몇 가지 구분 문자만 (최대 80자).
    TOKEN = /\A[A-Za-z0-9_:.-]{1,80}\z/

    # 업무 규칙 위반으로 거절된 요청을 info 수준으로 기록한다 (호출자의 입력 문제, 시스템 결함 아님).
    def self.business_rejection(trace:, action:, code:)
      emit("wms.business_rejection", :info, trace: trace, action: safe(action), code: safe(code))
    end

    # BUSY 재시도 소진, DB 오류, 저장소 장애 등 시스템 결함을 error 수준으로 기록한다.
    # 예외 메시지에는 민감한 값이 있을 수 있으므로 예외 클래스 이름만 남긴다.
    def self.system_fault(trace:, action:, error:, attempts: nil)
      emit("wms.system_fault", :error, trace: trace, action: safe(action), error_class: error.class.name,
                                       busy: Busy.busy?(error), attempts: attempts)
    end

    # 운영자가 즉시 확인해야 하는 알람을 기록한다 (예: DENIED_AUDIT_WRITE_FAILED).
    # 필드 값은 정수이거나 TOKEN 형식을 만족할 때만 그대로 남기고, 그 외에는 "UNKNOWN" 으로 대체한다.
    def self.alarm(event, **fields)
      emit("wms.alarm", :error, { event: safe(event) }.merge(fields.transform_values { |v| v.is_a?(Integer) ? v : (TOKEN.match?(v.to_s) ? v.to_s : "UNKNOWN") }))
    end

    # CODE 형식에 맞는 값만 문자열로 돌려주고, 그렇지 않으면 "UNKNOWN" 을 돌려준다 (로그 주입 방지).
    def self.safe(value) = CODE.match?(value.to_s) ? value.to_s : "UNKNOWN"

    # 보고 행위가 보고 대상인 원래 실패를 가려서는 안 된다.
    # 로그 장치나 구독자가 고장 나도 여기서 예외를 삼키고(최후 수단은 stderr),
    # 호출자가 최초의 거절이나 장애를 그대로 발생시킬 수 있게 한다 (D19).
    def self.emit(name, level, payload)
      begin
        # nil 값을 제외한 payload 를 "키=값" 형태로 한 줄 로그에 남긴다.
        Rails.logger.public_send(level, "[wms][#{name}] #{payload.compact.map { |k, v| "#{k}=#{v}" }.join(' ')}")
      rescue StandardError => e
        last_resort(name, e)
      end
      begin
        # 로그 실패와 무관하게 구독자에게도 이벤트를 전달한다.
        ActiveSupport::Notifications.instrument(name, payload)
      rescue StandardError => e
        last_resort(name, e)
      end
      nil
    end

    # 로그와 알림이 모두 실패했을 때의 최후 수단: stderr 에 클래스 이름만 출력한다. 이것마저 실패하면 무시한다.
    def self.last_resort(name, error)
      warn "[wms][#{name}] report delivery failed: #{error.class}"
    rescue StandardError
      nil
    end
    private_class_method :last_resort
    private_class_method :emit
  end
end
