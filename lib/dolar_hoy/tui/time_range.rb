module DolarHoy
  module TUI
    module TimeRange
      VALUES = %i[day five_days month year five_years all].freeze
      LABELS = {
        day: '1D',
        five_days: '5D',
        month: '1M',
        year: '1Y',
        five_years: '5Y',
        all: 'Max'
      }.freeze
      DEFAULT = :day
      DAY_SECONDS = 86_400

      module_function

      def normalize(value)
        VALUES.include?(value) ? value : DEFAULT
      end

      def next(value)
        VALUES[(VALUES.index(normalize(value)) + 1) % VALUES.size]
      end

      def label(value)
        LABELS.fetch(normalize(value))
      end

      def start_index(value, times)
        return 0 if normalize(value) == :all || times.empty?

        latest = times.compact.max
        return 0 unless latest

        cutoff = cutoff(value, latest)
        return 0 unless cutoff

        times.index { |time| time && time >= cutoff } || times.size
      end

      def cutoff(value, latest)
        return nil if normalize(value) == :all

        local = latest.getlocal
        day_start = Time.local(local.year, local.month, local.day)
        case normalize(value)
        when :day then day_start
        when :five_days then day_start - (4 * DAY_SECONDS)
        when :month then day_start - (30 * DAY_SECONDS)
        when :year then day_start - (365 * DAY_SECONDS)
        when :five_years then day_start - (5 * 365 * DAY_SECONDS)
        end
      end
    end
  end
end
