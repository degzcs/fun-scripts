module DolarHoy
  module TUI
    State = Struct.new(
      :interval, :selected, :snapshots, :history, :history_times, :fetching, :quit, :status,
      :filter, :db_stats, :growth_group, :language, :selected_index, :zoom_level, :range,
      keyword_init: true
    ) do
      def self.initial(interval: 300.0, selected: :te, sources: %i[te trm], filter: nil, language: :en, range: TimeRange::DEFAULT)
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
          range: TimeRange.normalize(range)
        )
      end
    end
  end
end
