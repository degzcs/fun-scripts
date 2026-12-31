module DolarHoy
  class SourceRegistry
    def initialize(http: HttpClient.new)
      @http = http
      @scrapers = {}
    end

    def register(key, scraper_class)
      @scrapers[key.to_sym] = scraper_class
      self
    end

    def keys
      @scrapers.keys
    end

    def compare_keys
      keys
    end

    def label_for(key)
      scraper_class_for(key).label
    end

    def fetch_rate(key)
      scraper_for(key).fetch
    end

    def self.default(http: HttpClient.new)
      new(http: http)
        .register(:te, TradingEconomicsScraper)
        .register(:trm, TrmScraper)
        .register(:google, GoogleFinanceScraper)
    end

    private

    def scraper_for(key)
      scraper_class_for(key).new(http: @http)
    end

    def scraper_class_for(key)
      @scrapers.fetch(key.to_sym) { raise UnknownSourceError, "Unknown source: #{key}" }
    end
  end
end
