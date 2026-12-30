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
      ANSI_REGEX = /\e\[[0-9;]*[a-zA-Z]/.freeze

      def initialize(width: 100, height: 30)
        @width = [width.to_i, 20].max
        @height = [height.to_i, 10].max
      end

      def render(state)
        footer_lines = footer(state)
        header_lines = [header(state), '']
        card_lines = cards(state) + ['']
        fixed_size = header_lines.size + card_lines.size + 1 + footer_lines.size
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
        right = "cada #{format_interval(state.interval)} · q salir · r refrescar · s fuente · g día/mes "
        gap = [@width - visible_length(left) - visible_length(right), 1].max
        content = "#{left}#{' ' * gap}#{right}"
        "#{HEADER_BG}#{BOLD}#{truncate(content, @width)}#{RESET}"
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
          left = card(state, keys[0], card_width)
          right = card(state, keys[1], @width - card_width - 3)
          (0...left.size).map { |i| "#{left[i]}   #{right[i]}" }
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
                       ' esperando datos...'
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
        parts << color(DIM, "actualizado #{snapshot.fetched_at.strftime('%H:%M:%S')}") if snapshot&.fetched_at
        parts << color(YELLOW, 'actualizando...') if state.fetching
        parts.compact.empty? ? '' : " #{parts.join('  ')}"
      end

      def chart_section(state, chart_height)
        selected = state.selected
        values = state.history[selected] || []
        label = state_label(selected)
        title = chart_title(label, values, state.filter)
        lines = [" #{color(CYAN, "#{BOLD}Historial · #{label}#{RESET}")}#{color(DIM, title)}"]

        chart_width = [@width - 2, 4].max
        if values.size < 2
          chart_height.times do |index|
            lines << (index.zero? ? " #{color(DIM, '(recolectando datos...)')}" : '')
          end
        else
          Chart.braille(values, width: chart_width, height: chart_height).each do |row|
            lines << " #{color(CYAN, row)}"
          end
        end
        lines
      end

      def chart_title(label, values, filter)
        base = if values.empty?
                 " · #{label} · 0 muestras"
               elsif values.size < 2
                 " · #{values.size} muestras"
               else
                 " · #{values.size} muestras · mín #{Formatter.format_cop(values.min)}" \
                 " · máx #{Formatter.format_cop(values.max)}"
               end
        filter ? "#{base} · filtro: #{filter}" : base
      end

      def footer(state)
        te = state.snapshots[:te]
        trm = state.snapshots[:trm]
        lines = [
          conversions_line(te, trm),
          difference_line(te, trm),
          *db_lines(state),
          status_line(state)
        ]
        lines.map { |line| " #{line}" }
      end

      def db_lines(state)
        stats = state.db_stats
        return [color(DIM, 'DB: sin almacenamiento'), ''] unless stats

        group_label = stats[:group] == :month ? 'mes' : 'día'
        summary = color(BOLD, "DB: #{Formatter.format_bytes(stats[:size_bytes])} · " \
                             "#{rows_label(stats[:rows])} · " \
                             "~#{Formatter.format_bytes(stats[:avg_row_bytes])}/fila")
        summary += color(DIM, " · crecimiento por #{group_label} (g)")
        periods_text = stats[:periods].map do |period|
          "#{period[:label]}: #{rows_label(period[:rows])} (#{Formatter.format_bytes(period[:bytes])})"
        end.join(' · ')
        growth = periods_text.empty? ? color(DIM, 'Sin registros aún') : periods_text
        [summary, growth]
      end

      def rows_label(count)
        "#{Formatter.format_cop(count)} #{count == 1 ? 'fila' : 'filas'}"
      end

      def conversions_line(te, trm)
        parts = []
        parts << "1 USD = #{Formatter.format_cop(te.rate)} COP (TE)" if te&.ok?
        parts << "1 USD = #{Formatter.format_cop(trm.rate)} COP (TRM)" if trm&.ok?
        parts.empty? ? color(DIM, 'esperando cotizaciones...') : color(BOLD, parts.join('  ·  '))
      end

      def difference_line(te, trm)
        return color(DIM, 'Diferencia TRM vs TE: —') unless te&.ok? && trm&.ok?

        diff = trm.rate - te.rate
        pct = diff / te.rate * 100
        diff_color = diff.negative? ? RED : GREEN
        sign = diff.negative? ? '' : '+'
        color(diff_color, "Diferencia TRM vs TE: #{sign}#{Formatter.format_cop(diff)} COP (#{Formatter.signed_number(pct)}%)")
      end

      def status_line(state)
        dot_color = state.fetching ? YELLOW : (state.status == 'ok' ? GREEN : RED)
        selected = state_label(state.selected)
        "#{color(dot_color, '●')} #{state.status} · fuente: #{selected}"
      end

      def state_label(source)
        @labels ||= {}
        @labels[source] ||= begin
          case source
          when :te then 'TradingEconomics'
          when :trm then 'TRM'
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
