module DolarHoy
  class AsyncWorker
    SLEEP_SLICE = 0.25

    def initialize(registry:, interval: 300.0, repository: nil, out: $stdout, error_out: $stderr)
      @registry = registry
      @interval = interval
      @out = out
      @error_out = error_out
      provider = RateProvider.new(registry)
      @provider = repository ? PersistingProvider.new(provider, repository) : provider
      @running = false
    end

    def run_once
      results = @provider.fetch(@registry.keys)
      results.each do |result|
        next if result.ok?

        @error_out.puts "Async fetch error (#{result.source}): #{result.error}"
      end
      results
    rescue StandardError => e
      @error_out.puts "Async fetch error: #{e.message}"
      nil
    end

    def stop!
      @running = false
    end

    def run
      @running = true
      previous_handlers = install_signal_handlers
      while @running
        run_once
        wait_interval
      end
    ensure
      restore_signal_handlers(previous_handlers) if previous_handlers
    end

    private

    def install_signal_handlers
      %w[INT TERM].to_h do |signal|
        [signal, Signal.trap(signal) { stop! }]
      end
    end

    def restore_signal_handlers(previous_handlers)
      previous_handlers.each do |signal, handler|
        Signal.trap(signal, handler || 'DEFAULT')
      end
    end

    def wait_interval
      deadline = monotonic_now + @interval
      while @running
        remaining = deadline - monotonic_now
        break if remaining <= 0

        sleep([remaining, SLEEP_SLICE].min)
      end
    end

    def monotonic_now
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
  end
end
