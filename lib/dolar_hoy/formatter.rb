module DolarHoy
  module Formatter
    module_function

    def format_number(number, decimals = 2)
      number == number.to_i ? number.to_i.to_s : number.round(decimals).to_s
    end

    def format_cop(number, decimals = 2)
      sign = number.negative? ? '-' : ''
      rounded = format("%.#{decimals}f", number.abs)
      integer, fraction = rounded.split('.')
      grouped = integer.reverse.scan(/\d{1,3}/).map(&:reverse).reverse.join('.')
      fraction = fraction.sub(/0+\z/, '')
      fraction.empty? ? "#{sign}#{grouped}" : "#{sign}#{grouped},#{fraction}"
    end

    def signed_number(number, decimals = 2)
      format("%+.#{decimals}f", number).tr('.', ',')
    end

    def format_bytes(bytes)
      return '0 B' if bytes.nil? || bytes <= 0

      if bytes < 1024
        "#{bytes} B"
      elsif bytes < 1024 * 1024
        "#{format('%.1f', bytes / 1024.0).tr('.', ',')} KB"
      else
        "#{format('%.1f', bytes / (1024.0 * 1024)).tr('.', ',')} MB"
      end
    end
  end
end
