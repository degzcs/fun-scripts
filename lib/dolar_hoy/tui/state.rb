module DolarHoy
  module TUI
    State = Struct.new(
      :interval, :selected, :snapshots, :history, :history_times, :fetching, :quit, :status,
      :filter, :db_stats, :growth_group, :language, :selected_index, :zoom_level, :range,
      :alert_threshold, :alert_armed, :alert_input, :alert_invalid, :alert_notice,
      keyword_init: true
    ) do
      def self.initial(interval: 300.0, selected: :te, sources: %i[te trm], filter: nil, language: :en,
                     range: TimeRange::DEFAULT, alert_threshold: nil, alert_armed: true, alert_input: nil,
                     alert_invalid: false, alert_notice: nil)
        new(
          interval: interval,
          selected: selected,
          snapshots: {},
          history: sources.to_h { |source| [source, []] },
          history_times: sources.to_h { |source| [source, []] },
          fetching: false,
          quit: false,
          status: 'starting',
          filter: filter,
          db_stats: nil,
          growth_group: :day,
          language: language,
          selected_index: nil,
          zoom_level: 0,
          range: TimeRange.normalize(range),
          alert_threshold: alert_threshold,
          alert_armed: alert_armed,
          alert_input: alert_input,
          alert_invalid: alert_invalid,
          alert_notice: alert_notice
        )
      end
    end
  end
end
