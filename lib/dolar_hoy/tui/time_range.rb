module DolarHoy
  module TUI
    module TimeRange
      VALUES = %i[day five_days ten_days thirty_days sixty_days all].freeze
      LABELS = {
        day: '1D',
        five_days: '5D',
        ten_days: '10D',
        thirty_days: '30D',
        sixty_days: '60D',
        all: 'MAX'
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
        when :ten_days then day_start - (9 * DAY_SECONDS)
        when :thirty_days then day_start - (29 * DAY_SECONDS)
        when :sixty_days then day_start - (59 * DAY_SECONDS)
        end
      end
    end
  end
end
