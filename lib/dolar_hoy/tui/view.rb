module DolarHoy
  module TUI
    class View
      RESET = "\e[0m".freeze
      BOLD = "\e[1m".freeze
      DIM = "\e[2m".freeze
      CYAN = "\e[36m".freeze
      GREEN = "\e[32m".freeze
      RED = "\e[31m".freeze
      YELLOW = "\e[33m".freeze
      GRAY = "\e[90m".freeze
      HEADER_BG = "\e[48;5;24m\e[38;5;231m".freeze
      ALERT_BG = "\e[48;5;52m\e[38;5;231m".freeze
      ANSI_REGEX = /\e\[[0-9;]*[a-zA-Z]/.freeze

      def initialize(width: 100, height: 30)
        @width = [width.to_i, 20].max
        @height = [height.to_i, 10].max
      end

      def render(state)
        footer_lines = footer(state)
        header_lines = [header(state), '']
        card_lines = cards(state) + ['']
        fixed_size = header_lines.size + card_lines.size + 1 + 2 + footer_lines.size
        chart_height = [@height - fixed_size, 2].max
        chart_lines = chart_section(state, chart_height)
        lines = header_lines + card_lines + chart_lines + footer_lines
        lines = lines.first(@height)
        lines << '' while lines.size < @height
        lines.map { |line| pad(truncate(line, @width), @width) }.join("\n") + RESET
      end

      private

      def header(state)
        left = " DOLAR HOY · USD/COP "
        controls = translate(state, :header_controls, interval: format_interval(state.interval))
        right = " #{controls} "
        gap = [@width - visible_length(left) - visible_length(right), 1].max
        content = "#{left}#{' ' * gap}#{right}"
        background = state.respond_to?(:alert_notice) && state.alert_notice ? ALERT_BG : HEADER_BG
        "#{background}#{BOLD}#{truncate(content, @width)}#{RESET}"
      end

      def format_interval(interval)
        if interval >= 60 && (interval % 60).zero?
          "#{interval.to_i / 60}m"
        else
          interval == interval.to_i ? "#{interval.to_i}s" : "#{interval}s"
        end
      end

      def cards(state)
        keys = state.history.keys
        return [] if keys.empty?

        if @width >= 76 && keys.size > 1
          card_width = (@width - 3) / 2
          keys.each_slice(2).flat_map do |pair|
            if pair[1]
              left = card(state, pair[0], card_width)
              right = card(state, pair[1], @width - card_width - 3)
              (0...left.size).map { |i| "#{left[i]}   #{right[i]}" }
            else
              card(state, pair[0], @width)
            end
          end
        else
          keys.flat_map { |key| card(state, key, @width) }
        end
      end

      def card(state, source, card_width)
        inner = card_width - 2
        snapshot = state.snapshots[source]
        label = state_label(source)
        selected = state.selected == source
        border_color = selected ? CYAN : GRAY
        title = " #{label} "
        top = "┌─#{title}#{'─' * [inner - visible_length(title) - 1, 0].max}┐"
        bottom = "└#{'─' * inner}┘"

        value_line = if snapshot&.ok?
                       " 1 USD ≈ #{Formatter.format_cop(snapshot.rate)} COP"
                     elsif snapshot&.error
                       " 1 USD ≈ — COP"
                     else
                       " #{translate(state, :waiting_data)}"
                     end

        detail = detail_line(state, source, snapshot)
        [
          color(border_color, top),
          "#{color(border_color, '│')}#{pad(truncate(selected ? "#{BOLD}#{value_line}#{RESET}" : value_line, inner), inner)}#{color(border_color, '│')}",
          "#{color(border_color, '│')}#{pad(truncate(detail, inner), inner)}#{color(border_color, '│')}",
          color(border_color, bottom)
        ]
      end

      def detail_line(state, source, snapshot)
        return color(RED, " error: #{snapshot.error}") if snapshot&.error

        series = state.history[source] || []
        parts = []
        if series.size >= 2
          diff = series[-1] - series[-2]
          pct = diff / series[-2] * 100
          color = diff.negative? ? RED : GREEN
          sign = diff.negative? ? '' : '+'
          parts << color(color, "Δ #{sign}#{Formatter.format_cop(diff)} COP (#{Formatter.signed_number(pct)}%)")
        end
        if snapshot&.fetched_at
          parts << color(DIM, translate(state, :updated_at, time: snapshot.fetched_at.strftime('%H:%M:%S')))
        end
        parts << color(YELLOW, translate(state, :updating)) if state.fetching
        parts.compact.empty? ? '' : " #{parts.join('  ')}"
      end

      def chart_section(state, chart_height)
        selected = state.selected
        full_values = state.history[selected] || []
        full_times = history_times_for(state, selected, full_values.size)
        values, times, point = chart_window(state, full_values, full_times)
        label = state_label(selected)
        title = chart_title(label, values, state.filter, language(state))
        heading = translate(state, :history_chart, label: label)
        lines = [
          " #{range_bar(state)}",
          " #{color(CYAN, "#{BOLD}#{heading}#{RESET}")}#{color(DIM, title)}"
        ]
        summary = selection_summary(state, point, language(state))
        lines << " #{color(YELLOW, summary)}" unless summary.empty?
        plot_height = summary.empty? ? chart_height : [chart_height - 1, 2].max

        if values.size < 2
          plot_height.times do |index|
            lines << (index.zero? ? " #{color(DIM, translate(state, :collecting))}" : '')
          end
          lines << ''
          return lines
        end

        labels = y_axis_labels(values)
        label_width = labels.values.map(&:length).max
        chart_width = [@width - label_width - 4, 4].max
        selected_col = selected_column(state, point, values.size, chart_width)
        Chart.braille(values, width: chart_width, height: plot_height).each_with_index do |row, index|
          if selected_col && selected_col < row.length
            chars = row.chars
            chars[selected_col] = color(YELLOW, '█')
            row = chars.join
          end
          y_label = y_axis_label(labels, label_width, index, plot_height)
          lines << " #{color(GRAY, "#{y_label} │")} #{color(CYAN, row)}"
        end
        lines << x_axis_line(times, label_width, chart_width, selected_col, point&.[](:time))
        lines
      end

      def selected_column(state, point, count, chart_width)
        return nil unless point && state.respond_to?(:selected_index) && state.selected_index
        return nil if count < 2

        position = point[:window_index]
        (position * (chart_width - 1) / (count - 1).to_f).round
      end

      def range_bar(state)
        active = TimeRange.normalize(state.range)
        pills = TimeRange::VALUES.map do |value|
          label = " #{TimeRange.label(value)} "
          value == active ? "#{HEADER_BG}#{BOLD}#{label}#{RESET}" : color(DIM, label)
        end.join(' ')
        "#{color(DIM, translate(state, :range_label))}  #{pills}"
      end

      def chart_window(state, values, times)
        return [values, times, nil] if values.empty?

        full_length = values.size
        aligned_times = times.size == full_length
        range = state.respond_to?(:range) ? TimeRange.normalize(state.range) : :all
        range_start = aligned_times ? TimeRange.start_index(range, times) : 0
        range_values = values[range_start..] || []
        range_times = aligned_times ? (times[range_start..] || []) : []
        length = range_values.size
        return [range_values, range_times, nil] if length.zero?

        zoom = [state.respond_to?(:zoom_level) ? state.zoom_level.to_i : 0, 0].max
        window = if zoom.zero?
                   length
                 else
                   [[(length.to_f / (2**zoom)).ceil, 2].max, length].min
                 end
        selected = state.respond_to?(:selected_index) ? state.selected_index : nil
        center = if selected && selected >= range_start && selected < full_length
                   selected - range_start
                 else
                   length - 1
                 end
        start = if window >= length
                  0
                else
                  [[center - (window / 2), 0].max, length - window].min
                end
        finish = start + window
        slice_times = aligned_times ? range_times[start...finish] : []
        point = {
          index: center + 1,
          window_index: center - start,
          total: length,
          value: range_values[center],
          time: aligned_times ? range_times[center] : nil
        }
        [range_values[start...finish], slice_times, point]
      end

      def selection_summary(state, point, language)
        return '' unless point

        time = point[:time] ? format_selected_time(point[:time]) : '--:--:--'
        summary = I18n.t(
          language, :selected_point,
          time: time, rate: Formatter.format_cop(point[:value]),
          index: point[:index], total: point[:total]
        )
        zoom = [state.respond_to?(:zoom_level) ? state.zoom_level.to_i : 0, 0].max
        summary += " · #{I18n.t(language, :zoom_level, factor: 2**zoom)}" if zoom.positive?
        summary
      end

      def format_selected_time(time)
        local = time.getlocal
        local.strftime('%d/%m %H:%M:%S')
      end

      def history_times_for(state, source, expected_size)
        all_times = state.respond_to?(:history_times) ? state.history_times : nil
        times = all_times&.[](source) || []
        times.size == expected_size ? times : []
      end

      def y_axis_labels(values)
        min, max = values.minmax
        {
          max: Formatter.format_cop(max),
          mid: Formatter.format_cop((min + max) / 2.0),
          min: Formatter.format_cop(min)
        }
      end

      def y_axis_label(labels, label_width, index, height)
        text = if index.zero?
                 labels[:max]
               elsif index == height - 1
                 labels[:min]
               elsif index == height / 2
                 labels[:mid]
               else
                 ''
               end
        text.rjust(label_width)
      end

      def x_axis_line(times, label_width, chart_width, selected_col = nil, selected_time = nil)
        prefix = "#{' ' * label_width} └"
        body = axis_body(times, chart_width + 1, selected_col, selected_time)
        " #{color(GRAY, "#{prefix}#{body}")}"
      end

      def axis_body(times, body_width, selected_col = nil, selected_time = nil)
        return '─' * body_width if times.size < 2

        span = (times.last - times.first).abs
        left = format_axis_time(times.first, span)
        right = format_axis_time(times.last, span)
        body = '─' * body_width
        if left.length + right.length + 1 <= body_width
          body[0, left.length] = left
          body[body_width - right.length, right.length] = right
        end
        overlay_selected_time(body, span, selected_col, selected_time)
        body
      end

      def overlay_selected_time(body, span, selected_col, selected_time)
        return unless selected_col && selected_time

        label = format_axis_time(selected_time, span)
        return if label.length > body.size - 1

        start = 1 + selected_col - (label.length / 2)
        start = [[start, 1].max, body.size - label.length].min
        body[start, label.length] = label
      end

      def format_axis_time(time, span)
        local = time.getlocal
        if span >= 86_400
          local.strftime('%d/%m %H:%M')
        elsif span >= 60
          local.strftime('%H:%M')
        else
          local.strftime('%H:%M:%S')
        end
      end

      def chart_title(label, values, filter, language)
        base = if values.empty?
                 I18n.t(language, :chart_empty, label: label)
               elsif values.size < 2
                 I18n.t(language, :chart_single)
               else
                 I18n.t(
                   language, :chart_multi,
                   count: values.size, min: Formatter.format_cop(values.min),
                   max: Formatter.format_cop(values.max)
                 )
               end
        filter ? I18n.t(language, :chart_filter, base: base, filter: filter) : base
      end

      def footer(state)
        counterpart = state.selected == :trm ? :te : state.selected
        counterpart_snapshot = state.snapshots[counterpart]
        trm = state.snapshots[:trm]
        language = language(state)
        lines = [
          conversions_line(counterpart_snapshot, trm, counterpart, language),
          difference_line(counterpart_snapshot, trm, counterpart, language),
          *db_lines(state),
          status_line(state)
        ]
        lines.map { |line| " #{line}" }
      end

      def db_lines(state)
        stats = state.db_stats
        language = language(state)
        return [color(DIM, I18n.t(language, :db_no_storage)), ''] unless stats

        group = I18n.t(language, stats[:group] == :month ? :growth_month : :growth_day)
        summary = color(BOLD, "DB: #{Formatter.format_bytes(stats[:size_bytes])} · " \
                             "#{rows_label(stats[:rows], language)} · " \
                             "~#{Formatter.format_bytes(stats[:avg_row_bytes])}/#{I18n.t(language, :row_unit)}")
        summary += color(DIM, I18n.t(language, :db_growth, group: group))
        periods_text = stats[:periods].map do |period|
          "#{period[:label]}: #{rows_label(period[:rows], language)} " \
            "(#{Formatter.format_bytes(period[:bytes])})"
        end.join(' · ')
        growth = periods_text.empty? ? color(DIM, I18n.t(language, :no_records)) : periods_text
        [summary, growth]
      end

      def rows_label(count, language)
        key = count == 1 ? :row : :rows
        "#{Formatter.format_cop(count)} #{I18n.t(language, key)}"
      end

      def conversions_line(source_snapshot, trm, source, language)
        parts = []
        if source_snapshot&.ok?
          parts << "1 USD = #{Formatter.format_cop(source_snapshot.rate)} COP (#{source_short_label(source)})"
        end
        parts << "1 USD = #{Formatter.format_cop(trm.rate)} COP (TRM)" if trm&.ok?
        parts.empty? ? color(DIM, I18n.t(language, :waiting_quotes)) : color(BOLD, parts.join('  ·  '))
      end

      def difference_line(source_snapshot, trm, source, language)
        label = source_short_label(source)
        unless source_snapshot&.ok? && trm&.ok?
          return color(DIM, I18n.t(language, :difference_none, source: label))
        end

        diff = trm.rate - source_snapshot.rate
        pct = diff / source_snapshot.rate * 100
        diff_color = diff.negative? ? RED : GREEN
        sign = diff.negative? ? '' : '+'
        amount = "#{sign}#{Formatter.format_cop(diff)} COP (#{Formatter.signed_number(pct)}%)"
        color(diff_color, I18n.t(language, :difference, source: label, amount: amount))
      end

      def source_short_label(source)
        case source
        when :te then 'TE'
        when :trm then 'TRM'
        when :google then 'Google'
        else source.to_s
        end
      end

      def status_line(state)
        return alert_prompt_line(state) if state.respond_to?(:alert_input) && !state.alert_input.nil?

        if state.respond_to?(:alert_notice) && state.alert_notice
          notice = state.alert_notice
          return color(RED, "#{BOLD}#{alert_notice_text(state, notice)}#{RESET}")
        end

        dot_color = state.fetching ? YELLOW : (state.status == 'ok' ? GREEN : RED)
        selected = state_label(state.selected)
        status = display_status(state)
        line = "#{color(dot_color, '●')} #{status} · #{translate(state, :source, source: selected)}"
        if state.respond_to?(:alert_threshold) && state.alert_threshold
          threshold = translate(state, :alert_threshold, threshold: Formatter.format_cop(state.alert_threshold))
          line = "#{line} · #{color(YELLOW, threshold)}"
        end
        line
      end

      def alert_prompt_line(state)
        line = color(YELLOW, "#{translate(state, :alert_prompt)}#{state.alert_input}_")
        line = "#{line} · #{color(RED, translate(state, :alert_invalid))}" if state.alert_invalid
        line
      end

      def alert_notice_text(state, notice)
        source = notice.respond_to?(:source) ? notice.source : notice[:source]
        rate = notice.respond_to?(:rate) ? notice.rate : notice[:rate]
        threshold = notice.respond_to?(:threshold) ? notice.threshold : notice[:threshold]
        translate(state, :alert_fired,
                  source: state_label(source),
                  rate: Formatter.format_cop(rate),
                  threshold: Formatter.format_cop(threshold))
      end

      def display_status(state)
        key = {
          'starting' => :status_starting,
          'fetching...' => :status_fetching,
          'ok' => :status_ok,
          'partial errors' => :status_partial,
          'refresh requested' => :status_refresh
        }[state.status]
        key ? translate(state, key) : state.status
      end

      def language(state)
        state.respond_to?(:language) && state.language ? state.language : :en
      end

      def translate(state, key, **vars)
        I18n.t(language(state), key, **vars)
      end

      def state_label(source)
        @labels ||= {}
        @labels[source] ||= begin
          case source
          when :te then 'TradingEconomics'
          when :trm then 'TRM'
          when :google then 'Google'
          else source.to_s
          end
        end
      end

      def color(code, text)
        "#{code}#{text}#{RESET}"
      end

      def visible_length(text)
        text.gsub(ANSI_REGEX, '').length
      end

      def truncate(text, width)
        return text if visible_length(text) <= width

        result = +''
        visible = 0
        text.scan(/(\e\[[0-9;]*[a-zA-Z])|(.)/m) do |escape, char|
          if escape
            result << escape
          elsif visible < width
            result << char
            visible += 1
          end
        end
        result << RESET
      end

      def pad(text, width)
        missing = width - visible_length(text)
        missing.positive? ? "#{text}#{' ' * missing}" : text
      end
    end
  end
end
