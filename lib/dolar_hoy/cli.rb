require 'optparse'

module DolarHoy
  class CLI
    include Formatter

    def initialize(registry: SourceRegistry.default, out: $stdout, tui_factory: nil, async_control: nil,
                   health_check: nil)
      @registry = registry
      @out = out
      @async_control = async_control
      @health_check = health_check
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

      return start_async(options) if options[:async_start]
      return stop_async if options[:async_stop]
      return show_info if options[:info]
      return run_async_worker(options) if options[:async_worker]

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
      worker_flag = argv.delete('--async-worker')
      options = {
        mode: nil, amount: nil, source: :te, compare: nil, rate: nil,
        once: false, tui: nil, interval: 60.0, store: false, db: nil,
        no_store: false, hours: nil, days: nil, async_start: false,
        async_stop: false, async_worker: !worker_flag.nil?, info: false
      }
      cli_flags = options[:async_worker]

      OptionParser.new do |opts|
        opts.banner = 'Usage: dolarhoy [--tui] [--cop AMOUNT | --usd AMOUNT] [--source SOURCE] ' \
                      '[--compare SOURCE] [--rate RATE] [--once] [--interval SECONDS]'
        opts.on('--tui', 'Launch terminal dashboard (default with no args)') { options[:tui] = true }
        opts.on('--once', 'Print the current rate once (legacy default)') do
          options[:once] = true
          cli_flags = true
        end
        opts.on('--interval SECONDS', Float, 'Polling interval for TUI/async (default 60)') do |value|
          options[:interval] = value
        end
        opts.on('--async-start', 'Start background rate collector (default every 60s)') do
          options[:async_start] = true
          cli_flags = true
        end
        opts.on('--async-stop', 'Stop background rate collector') do
          options[:async_stop] = true
          cli_flags = true
        end
        info = lambda do |_value|
          options[:info] = true
          cli_flags = true
        end
        opts.on('--info', 'Show async worker health and resource warnings', &info)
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
      RateRepository.new(db_path(options))
    rescue StandardError => e
      out.puts "❌ DB error: #{e.message}"
      nil
    end

    def db_path(options)
      env_path = ENV['DOLARHOY_DB']
      options[:db] || (env_path unless env_path.to_s.empty?) || default_db_path
    end

    def start_async(options)
      existing = async_control.running_pid
      if existing
        out.puts "⚠️ Async already running (pid #{existing})"
        return
      end

      args = ['--async-worker', '--interval', options[:interval].to_s, '--db', db_path(options)]
      pid = async_control.start(args: args)
      out.puts "✅ Async started (pid #{pid})"
    rescue StandardError => e
      out.puts "❌ Async error: #{e.message}"
    end

    def stop_async
      pid = async_control.running_pid
      unless pid
        out.puts 'ℹ️ Async is not running'
        return
      end

      if async_control.stop
        out.puts "🛑 Async stopped (pid #{pid})"
      else
        out.puts "❌ Could not stop async process (pid #{pid})"
      end
    rescue StandardError => e
      out.puts "❌ Async error: #{e.message}"
    end

    def async_control
      @async_control ||= AsyncControl.new(
        pid_path: File.join(async_dir, 'dolarhoy.pid'),
        log_path: File.join(async_dir, 'dolarhoy.log')
      )
    end

    def async_dir
      ENV['DOLARHOY_RUN_DIR'] || File.join(Dir.home, '.local', 'share', 'dolarhoy')
    end

    def show_info
      health_check.report
    end

    def health_check
      @health_check ||= Ops::Health.new(control: async_control, out: out)
    end

    def run_async_worker(options)
      repository = open_repository(options)
      return if repository.nil?

      worker = AsyncWorker.new(
        registry: registry, interval: options[:interval], repository: repository, out: out, error_out: out
      )
      worker.run
    ensure
      repository&.close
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

      if options[:async_start] && options[:async_stop]
        out.puts '❌ use either --async-start or --async-stop'
        return false
      end

      if options[:async_start] && options[:no_store]
        out.puts '❌ --async-start requires storage'
        return false
      end

      if options[:info] && (options[:async_start] || options[:async_stop])
        out.puts '❌ --info cannot be combined with async start/stop'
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
