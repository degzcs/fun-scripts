module DolarHoy
  module TUI
    module Messages
      FetchStarted = Struct.new(:at, keyword_init: true)
      Fetched = Struct.new(:results, keyword_init: true)
      Failed = Struct.new(:error, keyword_init: true)
      Key = Struct.new(:key, keyword_init: true)
      SelectSource = Struct.new(:source, keyword_init: true)
      SelectGrowthGroup = Struct.new(:group, keyword_init: true)
      MoveSelection = Struct.new(:delta, keyword_init: true)
      Zoom = Struct.new(:delta, keyword_init: true)
      SelectRange = Struct.new(:range, keyword_init: true)
      AlertNotice = Struct.new(:source, :rate, :threshold, keyword_init: true)
      DbStats = Struct.new(:stats, keyword_init: true)
      Quit = Struct.new()
    end
  end
end
