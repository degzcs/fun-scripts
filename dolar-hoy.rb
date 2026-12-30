require 'net/http'
require 'uri'
require 'nokogiri'

# TODO: convert this in a class and then add these methods/features:
# 1. Convert any amount from USD to COP and viceversa
def fetch_usd_cop_from_te
  uri = URI("https://tradingeconomics.com/colombia/currency")
  request = Net::HTTP::Get.new(uri)
  request['User-Agent'] = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36'
  request['Accept'] = 'text/html,application/xhtml+xml'
  response = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |http| http.request(request) }

  unless response.is_a?(Net::HTTPSuccess)
    puts "❌ Request failed with HTTP #{response.code}"
    return nil
  end

  doc = Nokogiri::HTML(response.body)

  rate_text = doc.at_css('.table-responsive table tr:nth-child(2) td:nth-child(2)')&.text ||
              doc.at_css('meta[name="description"]')&.[]('content')&.match(/exchange rate (?:rose|fell|remained|stood) to ([\d,.]+)/)&.[](1)

  if rate_text && rate_text.match(/[\d,]+(\.\d+)?/)
    rate = rate_text.strip.delete(',').to_f
    puts "💵 1 USD ≈ #{rate.round(2)} COP"
    rate
  else
    puts "❌ Could not parse the USD/COP rate"
    nil
  end
end

fetch_usd_cop_from_te
