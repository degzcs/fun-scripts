module DolarHoy
  class RateScraper
    def initialize(http: HttpClient.new)
      @http = http
    end

    def self.label
      name
    end

    def fetch
      raise NotImplementedError
    end

    private

    attr_reader :http

    def parse_number(text)
      raise ParseError, 'Could not parse the USD/COP rate' unless text && text.match(/[\d,]+(\.\d+)?/)

      text.strip.delete(',').to_f
    end
  end
end
