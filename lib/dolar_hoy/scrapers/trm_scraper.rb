require 'json'

module DolarHoy
  class TrmScraper < RateScraper
    URL = 'https://www.datos.gov.co/resource/32sa-8pi3.json?$limit=1&$order=vigenciadesde DESC'

    def self.label
      'TRM'
    end

    def fetch
      body = http.get(URL, accept: 'application/json')
      data = JSON.parse(body)
      parse_number(data.first&.[]('valor'))
    rescue JSON::ParserError
      raise ParseError, 'Could not parse the USD/COP rate'
    end
  end
end
