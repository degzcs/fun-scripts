module DolarHoy
  class StaticRate
    def initialize(rate)
      @rate = rate
    end

    def fetch
      @rate
    end
  end
end
