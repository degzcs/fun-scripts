require 'net/http'
require 'uri'
require 'nokogiri'
require 'optparse'

class DolarHoy
  URL = 'https://tradingeconomics.com/colombia/currency'
  USER_AGENT = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36'

  def initialize
    @rate = nil
  end

  def run(argv)
    mode = nil
    amount = nil

    OptionParser.new do |opts|
      opts.banner = 'Usage: dolarhoy [--cop AMOUNT | --usd AMOUNT]'
      opts.on('--cop AMOUNT', Float, 'Convert COP to USD') do |value|
        mode = :cop
        amount = value
      end
      opts.on('--usd AMOUNT', Float, 'Convert USD to COP') do |value|
        mode = :usd
        amount = value
      end
    end.parse!(argv)

    rate = fetch_rate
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
    rounded = format("%.#{decimals}f", number)
    integer, fraction = rounded.split('.')
    grouped = integer.reverse.scan(/\d{1,3}/).map(&:reverse).reverse.join('.')
    fraction = fraction.sub(/0+\z/, '')
    fraction.empty? ? grouped : "#{grouped},#{fraction}"
  end

  def fetch_rate
    response = get(URL)
    unless response.is_a?(Net::HTTPSuccess)
      puts "❌ Request failed with HTTP #{response.code}"
      return nil
    end

    doc = Nokogiri::HTML(response.body)
    rate_text = actual_cell(doc) ||
                doc.at_css('meta[name="description"]')&.[]('content')
                   &.match(/exchange rate (?:rose|fell|remained|stood) to ([\d,.]+)/)&.[](1)

    if rate_text && rate_text.match(/[\d,]+(\.\d+)?/)
      @rate = rate_text.strip.delete(',').to_f
    else
      puts '❌ Could not parse the USD/COP rate'
      nil
    end
  end

  def actual_cell(doc)
    doc.at_css('.table-responsive table tr:nth-child(2) td:nth-child(2)')&.text
  end

  def get(url)
    uri = URI(url)
    request = Net::HTTP::Get.new(uri)
    request['User-Agent'] = USER_AGENT
    request['Accept'] = 'text/html,application/xhtml+xml'
    Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |http| http.request(request) }
  end
end

DolarHoy.new.run(ARGV) if __FILE__ == $PROGRAM_NAME
