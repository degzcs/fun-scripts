require 'nokogiri'

module DolarHoy
  class GoogleFinanceScraper < RateScraper
    URL = 'https://www.google.com/finance/quote/USD-COP?hl=en&gl=us'
    USER_AGENT = 'Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)'

    def self.label
      'Google'
    end

    def fetch
      doc = Nokogiri::HTML(http.get(URL, user_agent: USER_AGENT))
      rate_text = doc.at_css('div.N6SYTe span')&.text ||
                  doc.at_css('[data-last-price]')&.[]('data-last-price')
      parse_number(rate_text)
    end
  end
end
