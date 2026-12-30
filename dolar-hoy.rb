require 'net/http'
require 'uri'
require 'nokogiri'
require 'optparse'
require 'json'

class DolarHoy
  URL = 'https://tradingeconomics.com/colombia/currency'
  TRM_URL = 'https://www.datos.gov.co/resource/32sa-8pi3.json?$limit=1&$order=vigenciadesde DESC'
  USER_AGENT = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36'

  def initialize
    @rate = nil
  end

  def run(argv)
    mode = nil
    amount = nil
    source = :te
    compare = nil

    OptionParser.new do |opts|
      opts.banner = 'Usage: dolarhoy [--cop AMOUNT | --usd AMOUNT] [--source te|trm] [--compare SOURCE]'
      opts.on('--source SOURCE', %w[te trm], 'Rate source: te (default) or trm') do |value|
        source = value.to_sym
      end
      opts.on('--compare SOURCE', %w[te], 'Compare official TRM with another source') do |value|
        compare = value.to_sym
      end
      opts.on('--cop AMOUNT', Float, 'Convert COP to USD') do |value|
        mode = :cop
        amount = value
      end
      opts.on('--usd AMOUNT', Float, 'Convert USD to COP') do |value|
        mode = :usd
        amount = value
      end
    end.parse!(argv)

    return compare_rates(compare, mode, amount) if compare

    rate = fetch_rate(source)
    return unless rate

    case mode
    when :cop
      usd = amount / rate
      puts "#{format_cop(amount)} COP ≈ #{usd == usd.to_i ? usd.to_i : usd.round(4)} USD"
    when :usd
      puts "#{format_number(amount)} USD ≈ #{format_cop(amount * rate)} COP"
    else
      puts "💵 1 USD ≈ #{format_cop(rate)} COP"
    end
  end

  private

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

  def compare_rates(source, mode, amount)
    trm = fetch_rate(:trm)
    return unless trm

    other = fetch_rate(source)
    return unless other

    diff = other - trm
    pct = diff / trm * 100

    puts "TRM (oficial): 1 USD ≈ #{format_cop(trm)} COP"
    puts "#{source_label(source)}: 1 USD ≈ #{format_cop(other)} COP"
    puts "Diferencia: #{format_cop(diff)} COP (#{signed_number(pct)}%)"

    case mode
    when :usd
      trm_cop = amount * trm
      other_cop = amount * other
      puts "#{format_number(amount)} USD con TRM ≈ #{format_cop(trm_cop)} COP"
      puts "#{format_number(amount)} USD con #{source_label(source)} ≈ #{format_cop(other_cop)} COP"
      puts "Diferencia: #{format_cop(other_cop - trm_cop)} COP"
    when :cop
      trm_usd = amount / trm
      other_usd = amount / other
      puts "#{format_cop(amount)} COP con TRM ≈ #{format_number(trm_usd, 4)} USD"
      puts "#{format_cop(amount)} COP con #{source_label(source)} ≈ #{format_number(other_usd, 4)} USD"
      puts "Diferencia: #{format_number(other_usd - trm_usd, 4)} USD"
    end
  end

  def source_label(source)
    source == :trm ? 'TRM' : 'TradingEconomics'
  end

  def fetch_rate(source)
    source == :trm ? fetch_trm_rate : fetch_te_rate
  end

  def fetch_te_rate
    response = get(URL)
    return handle_failure(response) unless response.is_a?(Net::HTTPSuccess)

    doc = Nokogiri::HTML(response.body)
    rate_text = actual_cell(doc) ||
                doc.at_css('meta[name="description"]')&.[]('content')
                   &.match(/exchange rate (?:rose|fell|remained|stood) to ([\d,.]+)/)&.[](1)

    parse_rate(rate_text)
  end

  def fetch_trm_rate
    response = get(TRM_URL, accept: 'application/json')
    return handle_failure(response) unless response.is_a?(Net::HTTPSuccess)

    data = JSON.parse(response.body)
    value = data.first&.[]('valor')
    parse_rate(value)
  rescue JSON::ParserError
    puts '❌ Could not parse the TRM rate'
    nil
  end

  def parse_rate(rate_text)
    if rate_text && rate_text.match(/[\d,]+(\.\d+)?/)
      @rate = rate_text.strip.delete(',').to_f
    else
      puts '❌ Could not parse the USD/COP rate'
      nil
    end
  end

  def handle_failure(response)
    puts "❌ Request failed with HTTP #{response.code}"
    nil
  end

  def actual_cell(doc)
    doc.at_css('.table-responsive table tr:nth-child(2) td:nth-child(2)')&.text
  end

  def get(url, accept: 'text/html,application/xhtml+xml')
    uri = URI(url)
    request = Net::HTTP::Get.new(uri)
    request['User-Agent'] = USER_AGENT
    request['Accept'] = accept
    Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |http| http.request(request) }
  end
end

DolarHoy.new.run(ARGV) if __FILE__ == $PROGRAM_NAME
