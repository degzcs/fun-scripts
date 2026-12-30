module DolarHoy
  module TUI
    State = Struct.new(
      :interval, :selected, :snapshots, :history, :fetching, :quit, :status,
      :filter, :db_stats, :growth_group,
      keyword_init: true
    ) do
      def self.initial(interval: 60.0, selected: :te, sources: %i[te trm], filter: nil)
        new(
          interval: interval,
          selected: selected,
          snapshots: {},
          history: sources.to_h { |source| [source, []] },
          fetching: false,
          quit: false,
          status: 'starting',
          filter: filter,
          db_stats: nil,
          growth_group: :day
        )
      end
    end
  end
end
