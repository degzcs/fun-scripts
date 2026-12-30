module DolarHoy
  RateResult = Struct.new(:source, :rate, :fetched_at, :error, keyword_init: true) do
    def ok?
      error.nil?
    end
  end

  class RateProvider
    def initialize(registry)
      @registry = registry
    end

    def fetch(sources)
      sources.map { |source| fetch_one(source) }
    end

    private

    def fetch_one(source)
      RateResult.new(source: source, rate: @registry.fetch_rate(source), fetched_at: Time.now, error: nil)
    rescue Error => e
      RateResult.new(source: source, rate: nil, fetched_at: Time.now, error: e.message)
    end
  end

  class PersistingProvider
    def initialize(provider, repository)
      @provider = provider
      @repository = repository
    end

    def fetch(sources)
      results = @provider.fetch(sources)
      @repository.save_results(results)
      results
    end
  end
end
