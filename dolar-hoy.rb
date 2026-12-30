# Usage:
#   dolarhoy                                     # current USD/COP rate (TradingEconomics)
#   dolarhoy --usd 1                             # 1 USD to COP
#   dolarhoy --cop 1000000                       # 1.000.000 COP to USD
#   dolarhoy --usd 1 --source trm                # use official TRM source
#   dolarhoy --compare te                        # compare official TRM vs TradingEconomics
#   dolarhoy --compare te --usd 1                # compare + conversions
#   dolarhoy --compare te --rate 3500            # compare vs a manual reference rate
#   dolarhoy --compare trm --usd 8100 --rate 3500 # compare manual rate vs official TRM
# Sources: te (TradingEconomics, default), trm (official Superfinanciera TRM)

require 'net/http'
require 'uri'
require 'nokogiri'
require 'optparse'
require 'json'

module DolarHoy
  class Error < StandardError; end
  class HttpError < Error; end
  class ParseError < Error; end
  class UnknownSourceError < Error; end

  class HttpClient
    USER_AGENT = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) ' \
                 'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36'

    def get(url, accept: 'text/html,application/xhtml+xml')
      uri = URI(url)
      request = Net::HTTP::Get.new(uri)
      request['User-Agent'] = USER_AGENT
      request['Accept'] = accept
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |http| http.request(request) }
      raise HttpError, "Request failed with HTTP #{response.code}" unless response.is_a?(Net::HTTPSuccess)

      response.body
    end
  end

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
      doc.at_css('.table-responsive table tr:nth-child(2) td:nth-child(2)')&.text
    end
  end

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

  class StaticRate
    def initialize(rate)
      @rate = rate
    end

    def fetch
      @rate
    end
  end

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
    end

    private

    def scraper_for(key)
      scraper_class_for(key).new(http: @http)
    end

    def scraper_class_for(key)
      @scrapers.fetch(key.to_sym) { raise UnknownSourceError, "Unknown source: #{key}" }
    end
  end

  class CLI
    def initialize(registry: SourceRegistry.default, out: $stdout)
      @registry = registry
      @out = out
    end

    def run(argv)
      options = parse_options(argv)
      return unless options
      return compare_rates(options) if options[:compare]

      rate = fetch_rate(options[:source])
      return unless rate

      case options[:mode]
      when :cop
        usd = options[:amount] / rate
        out.puts "#{format_cop(options[:amount])} COP ≈ #{format_number(usd, 4)} USD"
      when :usd
        out.puts "#{format_number(options[:amount])} USD ≈ #{format_cop(options[:amount] * rate)} COP"
      else
        out.puts "💵 1 USD ≈ #{format_cop(rate)} COP"
      end
    end

    private

    attr_reader :registry, :out

    def parse_options(argv)
      options = { mode: nil, amount: nil, source: :te, compare: nil, rate: nil }

      OptionParser.new do |opts|
        opts.banner = 'Usage: dolarhoy [--cop AMOUNT | --usd AMOUNT] [--source SOURCE] ' \
                      '[--compare SOURCE] [--rate RATE]'
        opts.on('--source SOURCE', registry.keys.map(&:to_s), 'Rate source: te (default) or trm') do |value|
          options[:source] = value.to_sym
        end
        opts.on('--compare SOURCE', registry.compare_keys.map(&:to_s), 'Compare official TRM with another source') do |value|
          options[:compare] = value.to_sym
        end
        opts.on('--cop AMOUNT', Float, 'Convert COP to USD') do |value|
          options[:mode] = :cop
          options[:amount] = value
        end
        opts.on('--usd AMOUNT', Float, 'Convert USD to COP') do |value|
          options[:mode] = :usd
          options[:amount] = value
        end
        opts.on('--rate RATE', Float, 'Manual reference rate for --compare (COP per USD)') do |value|
          options[:rate] = value
        end
      end.parse!(argv)

      if options[:rate] && !options[:compare]
        out.puts '❌ --rate requires --compare'
        return nil
      end

      if options[:compare] == :trm && options[:rate].nil?
        out.puts '❌ --compare trm requires --rate'
        return nil
      end

      options
    rescue OptionParser::ParseError => e
      out.puts "❌ #{e.message}"
      nil
    end

    def fetch_rate(source)
      registry.fetch_rate(source)
    rescue Error => e
      out.puts "❌ #{e.message}"
      nil
    end

    def compare_rates(options)
      manual = !options[:rate].nil?
      reference = manual ? StaticRate.new(options[:rate]) : nil
      trm = manual ? reference.fetch : fetch_rate(:trm)
      return unless trm

      source = options[:compare]
      other = fetch_rate(source)
      return unless other

      diff = other - trm
      pct = diff / trm * 100
      ref_header = manual ? 'Referencia (manual)' : 'TRM (oficial)'
      ref_short = manual ? 'Referencia (manual)' : 'TRM'

      out.puts "#{ref_header}: 1 USD ≈ #{format_cop(trm)} COP"
      out.puts "#{registry.label_for(source)}: 1 USD ≈ #{format_cop(other)} COP"
      out.puts "Diferencia: #{format_cop(diff)} COP (#{signed_number(pct)}%)"

      compare_conversion(options, trm, other, source, ref_short)
    end

    def compare_conversion(options, trm, other, source, ref_short)
      label = registry.label_for(source)

      case options[:mode]
      when :usd
        amount = options[:amount]
        trm_cop = amount * trm
        other_cop = amount * other
        out.puts "#{format_number(amount)} USD con #{ref_short} ≈ #{format_cop(trm_cop)} COP"
        out.puts "#{format_number(amount)} USD con #{label} ≈ #{format_cop(other_cop)} COP"
        out.puts "Diferencia: #{format_cop(other_cop - trm_cop)} COP"
      when :cop
        amount = options[:amount]
        trm_usd = amount / trm
        other_usd = amount / other
        out.puts "#{format_cop(amount)} COP con #{ref_short} ≈ #{format_number(trm_usd, 4)} USD"
        out.puts "#{format_cop(amount)} COP con #{label} ≈ #{format_number(other_usd, 4)} USD"
        out.puts "Diferencia: #{format_number(other_usd - trm_usd, 4)} USD"
      end
    end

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
  end
end

DolarHoy::CLI.new.run(ARGV) if __FILE__ == $PROGRAM_NAME
