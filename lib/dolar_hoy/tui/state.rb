module DolarHoy
  module TUI
    State = Struct.new(
      :interval, :selected, :snapshots, :history, :history_times, :fetching, :quit, :status,
      :filter, :db_stats, :growth_group, :language,
      keyword_init: true
    ) do
      def self.initial(interval: 60.0, selected: :te, sources: %i[te trm], filter: nil, language: :en)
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
          language: language
        )
      end
    end
  end
end
