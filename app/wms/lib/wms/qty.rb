module Wms
  # ADR-DEV-005 / P09-04 API contract 2: quantities leave the API as decimal strings with three digits ("12.500").
  # No Float arithmetic: values are read as BigDecimal from their text form.
  module Qty
    module_function

    # A decimal column value (Integer, Float or String from the driver) -> "12.500".
    def text(value)
      return nil if value.nil?

      decimal = BigDecimal(value.to_s).round(3)
      return "0.000" if decimal.zero?

      whole, frac = decimal.to_s("F").split(".")
      "#{whole}.#{frac.to_s.ljust(3, '0')[0, 3]}"
    end

    # For status screens only: thousands separators and no trailing zeros ("1,451", "12.5").
    def short(value)
      whole, frac = text(value || 0).split(".")
      frac = frac.sub(/0+\z/, "")
      "#{whole.gsub(/(?<=\d)(?=(\d{3})+\z)/, ',')}#{".#{frac}" unless frac.empty?}"
    end

    # A stored milli-unit integer (count_evidence.*_milli) -> "12.500".
    def milli_text(milli)
      return nil if milli.nil?

      sign = milli.negative? ? "-" : ""
      "#{sign}#{milli.abs / 1000}.#{format('%03d', milli.abs % 1000)}"
    end
  end
end
