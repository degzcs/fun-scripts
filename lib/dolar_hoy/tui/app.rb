module DolarHoy
  module TUI
    class App
      def initialize(registry: SourceRegistry.default, out: $stdout, input: $stdin, interval: 300.0,
                     provider: nil, screen: nil, clock: -> { Time.now }, repository: nil, since: nil,
                     filter: nil, language: :en)
        @registry = registry
        @interval = interval
        @repository = repository
        @since = since
        @filter = filter
        @language = language
        @provider = provider || RateProvider.new(registry)
        @provider = PersistingProvider.new(@provider, repository) if repository
        @screen = screen || Screen.new(input: input, out: out)
        @clock = clock
        @queue = Queue.new
        @fetch_thread = nil
      end

      def run
        state = State.initial(
          interval: @interval, sources: @registry.keys, selected: @registry.keys.first,
          filter: @filter, language: @language
        )
        state = seed_history(state)
        state = load_stats(state)
        @resized = false
        previous_winch = Signal.trap('WINCH') { @resized = true }
        @screen.with_screen do
          state = Update.update(state, Messages::FetchStarted.new(at: @clock.call))
          launch_fetch
          draw(state)
          next_fetch_at = @clock.call + @interval
          until state.quit
            changed = false
            new_state = drain(state)
            changed = true unless new_state.equal?(state)
            state = new_state
            key = @screen.read_key(0.25)
            if key
              state = Update.update(state, Messages::Key.new(key: key))
              key_name = key.respond_to?(:downcase) ? key.downcase : key.to_s.downcase
              state = load_stats(state) if key_name == 'g'
              changed = true
            end
            key_name = key.respond_to?(:downcase) ? key.downcase : key.to_s.downcase
            if key_name == 'r' && !state.fetching
              state = Update.update(state, Messages::FetchStarted.new(at: @clock.call))
              launch_fetch
              next_fetch_at = @clock.call + @interval
              changed = true
            end
            if !state.fetching && @clock.call >= next_fetch_at
              state = Update.update(state, Messages::FetchStarted.new(at: @clock.call))
              launch_fetch
              next_fetch_at = @clock.call + @interval
              changed = true
            end
            if @resized
              @resized = false
              changed = true
            end
            draw(state) if changed
          end
        end
        state
      ensure
        Signal.trap('WINCH', previous_winch || 'DEFAULT') if defined?(previous_winch) && previous_winch
        @fetch_thread&.join
      end

      private

      def seed_history(state)
        return state unless @repository

        series = state.history.keys.to_h do |source|
          if @since
            [source, @repository.history_series(source, since: @since)]
          else
            [source, @repository.history_series(source, limit: Update::HISTORY_LIMIT)]
          end
        end
        state.dup.tap do |next_state|
          next_state.history = series.transform_values { |rows| rows.map(&:first) }
          next_state.history_times = series.transform_values { |rows| rows.map(&:last) }
        end
      end

      def drain(state)
        loop do
          message = @queue.pop(true)
          state = Update.update(state, message)
          state = load_stats(state) if message.is_a?(Messages::Fetched)
        end
      rescue ThreadError
        state
      end

      def load_stats(state)
        return state unless @repository

        stats = @repository.stats(group: state.growth_group)
        Update.update(state, Messages::DbStats.new(stats: stats))
      rescue StandardError
        state
      end

      def launch_fetch
        @fetch_thread = Thread.new do
          results = @provider.fetch(@registry.keys)
          @queue << Messages::Fetched.new(results: results)
        rescue StandardError => e
          @queue << Messages::Failed.new(error: e.message)
        end
      end

      def draw(state)
        width, height = @screen.size
        @screen.draw(View.new(width: width, height: height).render(state))
      end
    end
  end
end
