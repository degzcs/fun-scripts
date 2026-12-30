require 'optparse'

module DolarHoy
  class CLI
    include Formatter

    def initialize(registry: SourceRegistry.default, out: $stdout, tui_factory: nil)
      @registry = registry
      @out = out
      @tui_factory = tui_factory || lambda do |opts, repository|
        since = history_since(opts)
        TUI::App.new(
          registry: registry, out: out, interval: opts[:interval], repository: repository,
          since: since, filter: history_filter_label(opts)
        )
      end
    end

    def run(argv)
      options = parse_options(argv)
      return unless options

      repository = nil
      begin
        if storage_enabled?(options)
          repository = open_repository(options)
          return if repository.nil?
        end
        return @tui_factory.call(options, repository).run if options[:tui]
        return compare_rates(options) if options[:compare]

        rate = fetch_rate(options[:source])
        return unless rate

        repository&.save_rate(options[:source], rate)

        case options[:mode]
        when :cop
          usd = options[:amount] / rate
          out.puts "#{format_cop(options[:amount])} COP ≈ #{format_number(usd, 4)} USD"
        when :usd
          out.puts "#{format_number(options[:amount])} USD ≈ #{format_cop(options[:amount] * rate)} COP"
        else
          out.puts "💵 1 USD ≈ #{format_cop(rate)} COP"
        end
      ensure
        repository&.close
      end
    end

    private

    attr_reader :registry, :out

    def parse_options(argv)
      options = {
        mode: nil, amount: nil, source: :te, compare: nil, rate: nil,
        once: false, tui: nil, interval: 60.0, store: false, db: nil,
        no_store: false, hours: nil, days: nil
      }
      cli_flags = false

      OptionParser.new do |opts|
        opts.banner = 'Usage: dolarhoy [--tui] [--cop AMOUNT | --usd AMOUNT] [--source SOURCE] ' \
                      '[--compare SOURCE] [--rate RATE] [--once] [--interval SECONDS]'
        opts.on('--tui', 'Launch terminal dashboard (default with no args)') { options[:tui] = true }
        opts.on('--once', 'Print the current rate once (legacy default)') do
          options[:once] = true
          cli_flags = true
        end
        opts.on('--interval SECONDS', Float, 'Polling interval for --tui (default 60)') do |value|
          options[:interval] = value
        end
        opts.on('--source SOURCE', registry.keys.map(&:to_s), 'Rate source: te (default) or trm') do |value|
          options[:source] = value.to_sym
          cli_flags = true
        end
        opts.on('--compare SOURCE', registry.compare_keys.map(&:to_s),
                'Compare official TRM with another source') do |value|
          options[:compare] = value.to_sym
          cli_flags = true
        end
        opts.on('--cop AMOUNT', Float, 'Convert COP to USD') do |value|
          options[:mode] = :cop
          options[:amount] = value
          cli_flags = true
        end
        opts.on('--usd AMOUNT', Float, 'Convert USD to COP') do |value|
          options[:mode] = :usd
          options[:amount] = value
          cli_flags = true
        end
        opts.on('--rate RATE', Float, 'Manual reference rate for --compare (COP per USD)') do |value|
          options[:rate] = value
          cli_flags = true
        end
        opts.on('--store', 'Save/load rates with SQLite (default on)') { options[:store] = true }
        opts.on('--no-store', 'Disable SQLite storage') { options[:no_store] = true }
        opts.on('--db PATH', 'SQLite DB path (default ~/.local/share/dolarhoy/rates.sqlite3)') do |value|
          options[:db] = value
        end
        opts.on('--hours N', Float, 'TUI: load history from the last N hours') do |value|
          options[:hours] = value
        end
        opts.on('--days N', Float, 'TUI: load history from the last N days') do |value|
          options[:days] = value
        end
      end.parse!(argv)

      options[:tui] = !cli_flags if options[:tui].nil?
      return nil unless validate(options)

      options
    rescue OptionParser::ParseError => e
      out.puts "❌ #{e.message}"
      nil
    end

    def storage_enabled?(options)
      !options[:no_store]
    end

    def open_repository(options)
      env_path = ENV['DOLARHOY_DB']
      path = options[:db] || (env_path unless env_path.to_s.empty?) || default_db_path
      RateRepository.new(path)
    rescue StandardError => e
      out.puts "❌ DB error: #{e.message}"
      nil
    end

    def history_since(options)
      return Time.now - (options[:hours] * 3600) if options[:hours]
      return Time.now - (options[:days] * 86_400) if options[:days]

      nil
    end

    def history_filter_label(options)
      return "últimas #{format_number(options[:hours])} h" if options[:hours]
      return "últimos #{format_number(options[:days])} d" if options[:days]

      'recientes'
    end

    def default_db_path
      File.join(Dir.home, '.local', 'share', 'dolarhoy', 'rates.sqlite3')
    end

    def validate(options)
      if options[:rate] && !options[:compare]
        out.puts '❌ --rate requires --compare'
        return false
      end

      if options[:compare] == :trm && options[:rate].nil?
        out.puts '❌ --compare trm requires --rate'
        return false
      end

      if options[:interval] <= 0
        out.puts '❌ --interval must be positive'
        return false
      end

      if options[:hours] && options[:days]
        out.puts '❌ use either --hours or --days'
        return false
      end

      if options[:hours] && options[:hours] <= 0
        out.puts '❌ --hours must be positive'
        return false
      end

      if options[:days] && options[:days] <= 0
        out.puts '❌ --days must be positive'
        return false
      end

      true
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
  end
end
