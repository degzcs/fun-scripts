require 'nokogiri'

module DolarHoy
  class TradingEconomicsScraper < RateScraper
    URL = 'https://tradingeconomics.com/colombia/currency'

    def self.label
      'TradingEconomics'
    end

    def fetch
      doc = Nokogiri::HTML(http.get(URL))
      rate_text = actual_cell(doc) ||
                  doc.at_css('meta[name="description"]')&.[]('content')
                     &.match(/exchange rate (?:rose|fell|remained|stood) to ([\d,.]+)/)&.[](1)
      parse_number(rate_text)
    end

    private

    def actual_cell(doc)
      doc.at_css('tr[data-symbol="USDCOP:CUR"] td#p')&.text ||
        doc.at_css('tr[data-symbol="USDCOP:CUR"] td:nth-child(2)')&.text ||
        doc.at_css('.table-responsive table tr:nth-child(2) td:nth-child(2)')&.text
    end
  end
end
