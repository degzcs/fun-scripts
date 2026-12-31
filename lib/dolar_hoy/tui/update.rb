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
        when Messages::SelectRange
          state.dup.tap do |next_state|
            next_state.range = TimeRange.normalize(message.range)
            next_state.selected_index = nil
          end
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
        selected = state.selected
        previous = history[selected]&.last
        if previous.nil? && snapshots[selected]&.ok?
          previous = snapshots[selected].rate
        end
        selected_result = results.find { |result| result.source == selected && result.ok? }

        results.each do |result|
          snapshots[result.source] = result
          next if result.error

          series = history[result.source] || []
          history[result.source] = (series + [result.rate]).last(HISTORY_LIMIT)
          time_series = history_times[result.source] || []
          history_times[result.source] = (time_series + [result.fetched_at || Time.now]).last(HISTORY_LIMIT)
        end

        armed = state.alert_armed.nil? ? true : state.alert_armed
        notice = nil
        threshold = state.alert_threshold
        if threshold.nil?
          armed = true
        elsif selected_result&.rate
          rate = selected_result.rate
          if armed && previous && previous < threshold && rate >= threshold
            armed = false
            notice = Messages::AlertNotice.new(source: selected, rate: rate, threshold: threshold)
          elsif !armed && rate < threshold
            armed = true
          end
        end

        state.dup.tap do |next_state|
          next_state.snapshots = snapshots
          next_state.history = history
          next_state.history_times = history_times
          next_state.fetching = false
          next_state.status = results.all?(&:ok?) ? 'ok' : 'partial errors'
          next_state.alert_armed = armed
          next_state.alert_notice = notice
        end
      end

      def handle_key(state, key)
        return update(state, Messages::Quit.new) if key == "\u0003"

        return handle_alert_key(state, key) unless state.alert_input.nil?

        case key
        when 'q', 'Q'
          update(state, Messages::Quit.new)
        when 's', 'S'
          cycle_source(state)
        when '1', '2', '3'
          source = state.history.keys[key.to_i - 1]
          source ? update(state, Messages::SelectSource.new(source: source)) : state
        when 'g', 'G'
          next_group = state.growth_group == :month ? :day : :month
          update(state, Messages::SelectGrowthGroup.new(group: next_group))
        when 'f', 'F'
          update(state, Messages::SelectRange.new(range: TimeRange.next(state.range)))
        when 'a', 'A'
          state.dup.tap do |next_state|
            next_state.alert_input = ''
            next_state.alert_invalid = false
          end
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

      def handle_alert_key(state, key)
        case key
        when "\r", "\n"
          parsed = parse_alert_threshold(state.alert_input)
          return state.dup.tap { |next_state| next_state.alert_invalid = true } if parsed == :invalid

          state.dup.tap do |next_state|
            next_state.alert_threshold = parsed
            next_state.alert_armed = true
            next_state.alert_input = nil
            next_state.alert_invalid = false
            next_state.alert_notice = nil
          end
        when "\e"
          state.dup.tap do |next_state|
            next_state.alert_input = nil
            next_state.alert_invalid = false
          end
        when "\u007f", "\b"
          state.dup.tap do |next_state|
            next_state.alert_input = (state.alert_input || '')[0...-1] || ''
            next_state.alert_invalid = false
          end
        else
          return state unless key.is_a?(String) && key.match?(/\A[0-9.,]\z/)

          state.dup.tap do |next_state|
            next_state.alert_input = "#{state.alert_input}#{key}"
            next_state.alert_invalid = false
          end
        end
      end

      def parse_alert_threshold(input)
        text = input.to_s.strip.tr(',', '.')
        return nil if text.empty?

        value = Float(text)
        value.finite? && value.positive? ? value : :invalid
      rescue ArgumentError
        :invalid
      end

      def move_selection(state, delta)
        values = state.history[state.selected] || []
        return state if values.empty?

        lower = visible_start(state, values.size)
        current = (state.selected_index || (values.size - 1)).clamp(lower, values.size - 1)
        next_index = (current + delta).clamp(lower, values.size - 1)
        state.dup.tap { |next_state| next_state.selected_index = next_index }
      end


      def visible_start(state, length)
        times = (state.history_times || {})[state.selected] || []
        return 0 unless times.size == length

        TimeRange.start_index(state.range, times).clamp(0, length - 1)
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
