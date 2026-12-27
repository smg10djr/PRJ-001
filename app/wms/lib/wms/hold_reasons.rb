module Wms
  # U-06: 보류 사유의 이름과 고를 수 있는 목록. 엔진에는 코드가 저장된다.
  # 공통코드 HOLD_REASON 이 있으면 그것을, 없으면 기본 목록을 쓴다 (기준단위 목록과 같은 방식).
  module HoldReasons
    DEFAULT = { "RECALL_REVIEW" => "회수 검토", "QUALITY_CHECK" => "품질 확인", "DAMAGE_CHECK" => "파손 확인", "EXPIRY_CHECK" => "유통기한 확인",
                "LABEL_CHECK" => "라벨·표시 확인", "OTHER" => "기타" }.freeze
    SYSTEM = { "PICK_SHORTAGE" => "피킹 부족(실사 대기)" }.freeze # 부족 신고가 만들며 사람이 고를 수 없다

    module_function

    # { 코드 => 이름 }. 엔진이 받지 않는 모양의 코드는 뺀다.
    def all
      rows = Sql.all("SELECT code, label FROM sys_code WHERE category='HOLD_REASON' AND code<>'' AND enabled=1 ORDER BY position, code")
      codes = rows.to_h { |row| [row[:code], row[:label]] }.select { |code, _label| code.match?(/\A[A-Z][A-Z0-9_]{0,39}\z/) && !SYSTEM.key?(code) }
      codes.empty? ? DEFAULT : codes
    end

    # 폼의 선택지 [[이름, 코드]]. 목록에 없는 value(거절된 폼의 값)도 남긴다.
    def options(value = nil)
      list = all.map(&:reverse)
      value.present? && list.none? { |_label, code| code == value } ? list + [[name(value), value]] : list
    end

    def name(code, names = DEFAULT) = SYSTEM[code] || names[code] || DEFAULT.fetch(code, code)
  end
end
