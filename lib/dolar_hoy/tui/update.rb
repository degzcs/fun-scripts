module DolarHoy
  module TUI
    module Update
      HISTORY_LIMIT = 20_000

      module_function

      def update(state, message)
        case message
        when Messages::FetchStarted
          state.dup.tap do |next_state|
            next_state.fetching = true
            next_state.status = 'fetching...'
          end
        when Messages::Fetched
          apply_results(state, message.results)
        when Messages::Failed
          state.dup.tap do |next_state|
            next_state.fetching = false
            next_state.status = "error: #{message.error}"
          end
        when Messages::Key
          handle_key(state, message.key)
        when Messages::SelectSource
          state.dup.tap do |next_state|
            next_state.selected = message.source
            next_state.selected_index = nil
            next_state.zoom_level = 0
          end
        when Messages::SelectGrowthGroup
          state.dup.tap { |next_state| next_state.growth_group = message.group }
        when Messages::MoveSelection
          move_selection(state, message.delta)
        when Messages::Zoom
          zoom(state, message.delta)
        when Messages::DbStats
          state.dup.tap do |next_state|
            next_state.db_stats = message.stats
            next_state.growth_group = message.stats[:group] if message.stats
          end
        when Messages::Quit
          state.dup.tap { |next_state| next_state.quit = true }
        else
          state
        end
      end

      def apply_results(state, results)
        snapshots = state.snapshots.dup
        history = state.history.transform_values(&:dup)
        history_times = (state.history_times || {}).transform_values(&:dup)

        results.each do |result|
          snapshots[result.source] = result
          next if result.error

          series = history[result.source] || []
          history[result.source] = (series + [result.rate]).last(HISTORY_LIMIT)
          time_series = history_times[result.source] || []
          history_times[result.source] = (time_series + [result.fetched_at || Time.now]).last(HISTORY_LIMIT)
        end

        state.dup.tap do |next_state|
          next_state.snapshots = snapshots
          next_state.history = history
          next_state.history_times = history_times
          next_state.fetching = false
          next_state.status = results.all?(&:ok?) ? 'ok' : 'partial errors'
        end
      end

      def handle_key(state, key)
        case key
        when 'q', 'Q', "\u0003"
          update(state, Messages::Quit.new)
        when 's', 'S'
          cycle_source(state)
        when '1'
          update(state, Messages::SelectSource.new(source: state.history.keys[0]))
        when '2'
          update(state, Messages::SelectSource.new(source: state.history.keys[1]))
        when 'g', 'G'
          next_group = state.growth_group == :month ? :day : :month
          update(state, Messages::SelectGrowthGroup.new(group: next_group))
        when 'r', 'R'
          state.dup.tap { |next_state| next_state.status = 'refresh requested' }
        when :left, 'h', 'H'
          update(state, Messages::MoveSelection.new(delta: -1))
        when :right, 'l', 'L'
          update(state, Messages::MoveSelection.new(delta: 1))
        when :up, '+', '=', 'k', 'K'
          update(state, Messages::Zoom.new(delta: 1))
        when :down, '-', '_', 'j', 'J'
          update(state, Messages::Zoom.new(delta: -1))
        else
          state
        end
      end

      def move_selection(state, delta)
        values = state.history[state.selected] || []
        return state if values.empty?

        current = state.selected_index || (values.size - 1)
        next_index = [[current + delta, 0].max, values.size - 1].min
        state.dup.tap { |next_state| next_state.selected_index = next_index }
      end

      def zoom(state, delta)
        level = [[(state.zoom_level || 0) + delta, 0].max, 14].min
        state.dup.tap { |next_state| next_state.zoom_level = level }
      end

      def cycle_source(state)
        keys = state.history.keys
        return state if keys.empty?

        index = keys.index(state.selected) || -1
        next_source = keys[(index + 1) % keys.size]
        update(state, Messages::SelectSource.new(source: next_source))
      end
    end
  end
end
