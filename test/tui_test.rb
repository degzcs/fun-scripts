require 'minitest/autorun'
require 'stringio'
require 'tmpdir'
require_relative '../dolar-hoy'

class RateProviderTest < Minitest::Test
  class StubRegistry
    def initialize(responses)
      @responses = responses
    end

    def fetch_rate(source)
      response = @responses.fetch(source)
      raise response if response.is_a?(Exception)

      response
    end
  end

  def test_returns_ok_result_per_source
    provider = DolarHoy::RateProvider.new(StubRegistry.new(te: 3489.55, trm: 3419.64))
    results = provider.fetch(%i[te trm])

    assert_equal %i[te trm], results.map(&:source)
    assert_in_delta 3489.55, results[0].rate, 0.001
    assert_in_delta 3419.64, results[1].rate, 0.001
    assert results.all?(&:ok?)
    assert results.all? { |result| result.fetched_at.is_a?(Time) }
  end

  def test_captures_errors_without_failing_other_sources
    responses = { te: DolarHoy::HttpError.new('Request failed with HTTP 403'), trm: 3419.64 }
    results = DolarHoy::RateProvider.new(StubRegistry.new(responses)).fetch(%i[te trm])

    refute results[0].ok?
    assert_equal 'Request failed with HTTP 403', results[0].error
    assert_nil results[0].rate
    assert results[1].ok?
  end
end

class UpdateTest < Minitest::Test
  def initial
    DolarHoy::TUI::State.initial(interval: 5.0)
  end

  def result(source, rate = nil, error = nil)
    DolarHoy::RateResult.new(source: source, rate: rate, fetched_at: Time.at(0), error: error)
  end

  def test_initial_state
    state = initial

    assert_equal 5.0, state.interval
    assert_equal :te, state.selected
    assert_equal :en, state.language
    assert_equal({}, state.snapshots)
    assert_equal({ te: [], trm: [] }, state.history)
    assert_equal({ te: [], trm: [] }, state.history_times)
    refute state.fetching
    refute state.quit
  end

  def test_fetch_started_sets_fetching
    state = DolarHoy::TUI::Update.update(initial, DolarHoy::TUI::Messages::FetchStarted.new(at: Time.at(0)))

    assert state.fetching
    assert_equal 'fetching...', state.status
  end

  def test_fetched_updates_snapshots_and_history
    message = DolarHoy::TUI::Messages::Fetched.new(
      results: [result(:te, 3489.55), result(:trm, 3419.64)]
    )
    state = DolarHoy::TUI::Update.update(initial, message)

    assert_in_delta 3489.55, state.snapshots[:te].rate, 0.001
    assert_in_delta 3419.64, state.snapshots[:trm].rate, 0.001
    assert_equal [3489.55], state.history[:te]
    assert_equal [3419.64], state.history[:trm]
    assert_equal [Time.at(0)], state.history_times[:te]
    assert_equal [Time.at(0)], state.history_times[:trm]
    refute state.fetching
    assert_equal 'ok', state.status
  end

  def test_fetched_appends_history_up_to_limit
    limit = DolarHoy::TUI::Update::HISTORY_LIMIT
    state = initial
    state.history[:te] = Array.new(limit) { |index| 3400.0 + index }
    message = DolarHoy::TUI::Messages::Fetched.new(results: [result(:te, 9999.0)])
    state = DolarHoy::TUI::Update.update(state, message)

    assert_equal limit, state.history[:te].size
    assert_equal 9999.0, state.history[:te].last
    refute_includes state.history[:te], 3400.0
  end

  def test_fetched_with_error_keeps_history
    state = DolarHoy::TUI::Update.update(initial, DolarHoy::TUI::Messages::Fetched.new(results: [result(:te, 3489.55)]))
    state = DolarHoy::TUI::Update.update(
      state,
      DolarHoy::TUI::Messages::Fetched.new(results: [result(:te, nil, 'boom'), result(:trm, 3419.64)])
    )

    assert_equal [3489.55], state.history[:te]
    assert_equal 'boom', state.snapshots[:te].error
    assert_equal 'partial errors', state.status
  end

  def test_failed_message_sets_status
    state = DolarHoy::TUI::Update.update(
      initial,
      DolarHoy::TUI::Messages::Failed.new(error: 'network down')
    )

    assert_equal 'error: network down', state.status
    refute state.fetching
  end

  def test_update_is_immutable
    state = initial
    updated = DolarHoy::TUI::Update.update(state, DolarHoy::TUI::Messages::Fetched.new(results: [result(:te, 1.0)]))

    refute_same state, updated
    assert_equal({}, state.snapshots)
    assert_equal [], state.history[:te]
  end

  def test_key_q_and_ctrl_c_quit
    q_state = DolarHoy::TUI::Update.update(initial, DolarHoy::TUI::Messages::Key.new(key: 'q'))
    ctrl_c_state = DolarHoy::TUI::Update.update(initial, DolarHoy::TUI::Messages::Key.new(key: "\u0003"))

    assert q_state.quit
    assert ctrl_c_state.quit
  end

  def test_key_s_cycles_source
    state = DolarHoy::TUI::Update.update(initial, DolarHoy::TUI::Messages::Key.new(key: 's'))
    assert_equal :trm, state.selected

    state = DolarHoy::TUI::Update.update(state, DolarHoy::TUI::Messages::Key.new(key: 's'))
    assert_equal :te, state.selected
  end

  def test_number_keys_select_source
    assert_equal :trm, DolarHoy::TUI::Update.update(initial, DolarHoy::TUI::Messages::Key.new(key: '2')).selected
    assert_equal :te, DolarHoy::TUI::Update.update(initial, DolarHoy::TUI::Messages::Key.new(key: '1')).selected
    three = DolarHoy::TUI::State.initial(sources: %i[te trm google])
    assert_equal :google, DolarHoy::TUI::Update.update(three, DolarHoy::TUI::Messages::Key.new(key: '3')).selected
  end

  def test_key_r_requests_refresh
    state = DolarHoy::TUI::Update.update(initial, DolarHoy::TUI::Messages::Key.new(key: 'r'))

    assert_equal 'refresh requested', state.status
  end

  def test_initial_can_use_spanish
    state = DolarHoy::TUI::State.initial(interval: 5.0, language: :es)

    assert_equal :es, state.language
  end

  def test_select_source_message
    state = DolarHoy::TUI::Update.update(initial, DolarHoy::TUI::Messages::SelectSource.new(source: :trm))

    assert_equal :trm, state.selected
  end

  def test_key_g_toggles_growth_group
    month_state = DolarHoy::TUI::Update.update(initial, DolarHoy::TUI::Messages::Key.new(key: 'g'))
    assert_equal :month, month_state.growth_group

    day_state = DolarHoy::TUI::Update.update(month_state, DolarHoy::TUI::Messages::Key.new(key: 'g'))
    assert_equal :day, day_state.growth_group
  end

  def test_key_f_cycles_chart_range_and_keeps_zoom
    state = initial
    state.selected_index = 1
    state.zoom_level = 2

    state = DolarHoy::TUI::Update.update(state, DolarHoy::TUI::Messages::Key.new(key: 'f'))
    assert_equal :five_days, state.range
    assert_nil state.selected_index
    assert_equal 2, state.zoom_level

    %i[ten_days thirty_days sixty_days all day].each do |expected|
      state = DolarHoy::TUI::Update.update(state, DolarHoy::TUI::Messages::Key.new(key: 'f'))
      assert_equal expected, state.range
    end
  end

  def test_move_selection_stays_within_range
    state = initial
    state.history[:te] = [1.0, 2.0, 3.0]
    state.history_times[:te] = [
      Time.local(2026, 12, 29, 10, 0),
      Time.local(2026, 12, 30, 10, 0),
      Time.local(2026, 12, 30, 11, 0)
    ]
    state.selected_index = 2

    state = DolarHoy::TUI::Update.update(state, DolarHoy::TUI::Messages::Key.new(key: :left))
    assert_equal 1, state.selected_index
    state = DolarHoy::TUI::Update.update(state, DolarHoy::TUI::Messages::Key.new(key: :left))
    assert_equal 1, state.selected_index
    state = DolarHoy::TUI::Update.update(state, DolarHoy::TUI::Messages::Key.new(key: :right))
    assert_equal 2, state.selected_index
  end

  def test_db_stats_message_updates_state
    stats = { size_bytes: 1024, rows: 3, avg_row_bytes: 341, group: :month, periods: [] }
    state = DolarHoy::TUI::Update.update(initial, DolarHoy::TUI::Messages::DbStats.new(stats: stats))

    assert_equal stats, state.db_stats
    assert_equal :month, state.growth_group
  end

  def test_initial_has_filter_and_stats_defaults
    state = initial

    assert_nil state.filter
    assert_nil state.db_stats
    assert_equal :day, state.growth_group
    assert_nil state.selected_index
    assert_equal 0, state.zoom_level
    assert_equal :day, state.range
  end

  def test_arrow_keys_select_point_and_zoom
    state = DolarHoy::TUI::Update.update(initial, DolarHoy::TUI::Messages::Fetched.new(
      results: [result(:te, 3400.0), result(:te, 3410.0), result(:te, 3420.0)]
    ))

    state = DolarHoy::TUI::Update.update(state, DolarHoy::TUI::Messages::Key.new(key: :left))
    assert_equal 1, state.selected_index
    state = DolarHoy::TUI::Update.update(state, DolarHoy::TUI::Messages::Key.new(key: :left))
    assert_equal 0, state.selected_index
    state = DolarHoy::TUI::Update.update(state, DolarHoy::TUI::Messages::Key.new(key: :right))
    assert_equal 1, state.selected_index

    state = DolarHoy::TUI::Update.update(state, DolarHoy::TUI::Messages::Key.new(key: :up))
    assert_equal 1, state.zoom_level
    state = DolarHoy::TUI::Update.update(state, DolarHoy::TUI::Messages::Key.new(key: :down))
    assert_equal 0, state.zoom_level
  end

  def test_selecting_source_resets_selection_and_zoom
    state = initial
    state.selected_index = 1
    state.zoom_level = 2
    state = DolarHoy::TUI::Update.update(state, DolarHoy::TUI::Messages::SelectSource.new(source: :trm))

    assert_nil state.selected_index
    assert_equal 0, state.zoom_level
  end
end

class FormatterTest < Minitest::Test
  def test_format_bytes
    assert_equal '0 B', DolarHoy::Formatter.format_bytes(0)
    assert_equal '512 B', DolarHoy::Formatter.format_bytes(512)
    assert_equal '1,0 KB', DolarHoy::Formatter.format_bytes(1024)
    assert_equal '1,5 KB', DolarHoy::Formatter.format_bytes(1536)
    assert_equal '1,0 MB', DolarHoy::Formatter.format_bytes(1024 * 1024)
  end
end

class ChartTest < Minitest::Test
  def test_braille_empty_returns_blank_lines
    lines = DolarHoy::TUI::Chart.braille([], width: 10, height: 3)

    assert_equal 3, lines.size
    assert_equal [' ' * 10] * 3, lines
  end

  def test_braille_returns_expected_dimensions
    lines = DolarHoy::TUI::Chart.braille([1, 2, 3, 2, 1], width: 20, height: 5)

    assert_equal 5, lines.size
    assert lines.all? { |line| line.length == 20 }
    assert lines.any? { |line| line.match?(/[\u2800-\u28FF]/) }
    refute_equal [' ' * 20] * 5, lines
  end

  def test_braille_single_value_draws
    lines = DolarHoy::TUI::Chart.braille([3400.0], width: 10, height: 3)

    assert lines.any? { |line| line.match?(/[\u2801-\u28FF]/) }
  end

  def test_braille_flat_values_draw
    lines = DolarHoy::TUI::Chart.braille([3400.0, 3400.0, 3400.0], width: 10, height: 3)

    assert lines.any? { |line| line.match?(/[\u2801-\u28FF]/) }
  end

  def test_sparkline
    line = DolarHoy::TUI::Chart.sparkline([1, 2, 3])

    assert_equal 3, line.length
    assert_equal %w[▁ ▅ █].join, line
  end

  def test_sparkline_flat_values
    assert_equal '▄▄▄', DolarHoy::TUI::Chart.sparkline([5, 5, 5])
  end

  def test_sparkline_width_slices_last_values
    assert_equal 2, DolarHoy::TUI::Chart.sparkline([1, 2, 3], width: 2).length
  end
end

class ViewTest < Minitest::Test
  ANSI = /\e\[[0-9;?]*[a-zA-Z]/

  def state_with_data
    state = DolarHoy::TUI::State.initial(interval: 5.0)
    state.snapshots = {
      te: DolarHoy::RateResult.new(source: :te, rate: 3489.55, fetched_at: Time.at(0), error: nil),
      trm: DolarHoy::RateResult.new(source: :trm, rate: 3419.64, fetched_at: Time.at(0), error: nil)
    }
    state.history = { te: [3480.0, 3489.55], trm: [3410.0, 3419.64] }
    state.history_times = {
      te: [Time.local(2026, 12, 30, 10, 0), Time.local(2026, 12, 30, 11, 0)],
      trm: [Time.local(2026, 12, 30, 10, 0), Time.local(2026, 12, 30, 11, 0)]
    }
    state.status = 'ok'
    state
  end

  def rendered(state = state_with_data, width: 100, height: 30)
    DolarHoy::TUI::View.new(width: width, height: height).render(state)
  end

  def test_renders_header
    assert_includes rendered, 'DOLAR HOY'
  end

  def test_renders_both_source_values
    output = rendered

    assert_includes output, 'TradingEconomics'
    assert_includes output, 'TRM'
    assert_includes output, '3.489,55'
    assert_includes output, '3.419,64'
  end

  def test_renders_delta_and_conversions
    output = rendered

    assert_includes output, 'Δ +9,55 COP (+0,27%)'
    assert_includes output, '1 USD = 3.489,55 COP (TE)'
    assert_includes output, 'TRM vs TE difference'
  end

  def test_renders_google_source_card
    state = state_with_data
    state.history[:google] = [3470.0, 3479.25]
    state.history_times[:google] = [
      Time.local(2026, 12, 30, 10, 0),
      Time.local(2026, 12, 30, 11, 0)
    ]
    state.snapshots[:google] = DolarHoy::RateResult.new(
      source: :google, rate: 3479.25, fetched_at: Time.at(0), error: nil
    )
    output = rendered(state)

    assert_includes output, 'Google'
    assert_includes output, '3.479,25'
  end

  def test_footer_stats_follow_selected_google_source
    state = state_with_data
    state.history[:google] = [3470.0, 3479.25]
    state.history_times[:google] = [
      Time.local(2026, 12, 30, 10, 0),
      Time.local(2026, 12, 30, 11, 0)
    ]
    state.snapshots[:google] = DolarHoy::RateResult.new(
      source: :google, rate: 3479.25, fetched_at: Time.at(0), error: nil
    )
    state.selected = :google
    output = rendered(state)

    assert_includes output, '1 USD = 3.479,25 COP (Google)'
    assert_includes output, 'TRM vs Google difference'
    refute_includes output, 'TRM vs TE difference'
  end

  def test_footer_stats_fall_back_to_te_when_selected_source_is_trm
    state = state_with_data
    state.selected = :trm
    output = rendered(state)

    assert_includes output, '1 USD = 3.489,55 COP (TE)'
    assert_includes output, 'TRM vs TE difference'
  end

  def test_renders_chart_title_with_min_max_and_samples
    output = rendered

    assert_includes output, 'History · TradingEconomics'
    assert_includes output, '2 samples'
    assert_includes output, 'min 3.480'
    assert_includes output, 'max 3.489,55'
  end

  def test_renders_range_pills_and_defaults_to_current_day
    state = state_with_data
    state.history[:te] = [3400.0, 3480.0, 3489.55]
    state.history_times[:te] = [
      Time.local(2026, 12, 29, 10, 0),
      Time.local(2026, 12, 30, 10, 0),
      Time.local(2026, 12, 30, 11, 0)
    ]

    output = rendered(state, width: 120, height: 32)
    stripped = output.gsub(ANSI, '')
    assert_includes stripped, 'range'
    assert_includes stripped, '1D'
    assert_includes stripped, '5D'
    assert_includes stripped, '10D'
    assert_includes stripped, '30D'
    assert_includes stripped, '60D'
    assert_includes stripped, 'MAX'
    assert_includes output, "\e[48;5;24m\e[38;5;231m\e[1m 1D \e[0m"
    assert_includes stripped, '2 samples'
    assert_includes stripped, 'min 3.480'
    assert_includes stripped, 'max 3.489,55'
    refute_includes stripped, 'min 3.400'

    state.range = :all
    all_output = rendered(state, width: 120, height: 32)
    assert_includes all_output, '3 samples'
    assert_includes all_output, 'min 3.400'
    assert_includes all_output, '29/12 10:00'
  end

  def test_range_filter_combines_with_zoom
    state = state_with_data
    state.history[:te] = [3400.0, 3485.0, 3489.55]
    state.history_times[:te] = [
      Time.local(2026, 12, 29, 10, 0),
      Time.local(2026, 12, 30, 10, 0),
      Time.local(2026, 12, 30, 11, 0)
    ]
    state.range = :day
    state.zoom_level = 1
    output = rendered(state, width: 120, height: 32)

    assert_includes output, '2 samples'
    assert_includes output, 'zoom ×2'
    assert_includes output, 'min 3.485'
  end

  def test_renders_chart_y_axis_ticks_and_time_span
    output = rendered

    assert_includes output, '3.489,55 │'
    assert_includes output, '3.484,78 │'
    assert_includes output, '3.480 │'
    assert_includes output, '└10:00'
    assert_includes output, '11:00'
  end

  def test_renders_date_time_axis_for_multi_day_span
    state = state_with_data
    state.range = :all
    state.history_times[:te] = [
      Time.local(2026, 12, 29, 10, 0),
      Time.local(2026, 12, 30, 11, 0)
    ]

    output = rendered(state)

    assert_includes output, '29/12 10:00'
    assert_includes output, '30/12 11:00'
  end

  def test_renders_error_state
    state = DolarHoy::TUI::State.initial(interval: 5.0)
    state.snapshots = {
      te: DolarHoy::RateResult.new(source: :te, rate: nil, fetched_at: Time.at(0), error: 'Request failed with HTTP 403')
    }

    assert_includes rendered(state), 'error: Request failed with HTTP 403'
  end

  def test_renders_empty_state
    output = rendered(DolarHoy::TUI::State.initial(interval: 5.0))

    assert_includes output, 'waiting for data...'
    assert_includes output, 'collecting data'
  end

  def test_output_has_exact_height_and_width
    output = rendered(state_with_data, width: 80, height: 24)
    lines = output.split("\n")

    assert_equal 24, lines.size
    lines.each do |line|
      assert_equal 80, line.gsub(ANSI, '').length
    end
  end

  def test_narrow_width_does_not_crash
    output = rendered(state_with_data, width: 40, height: 15)

    assert_equal 15, output.split("\n").size
    assert_includes output, 'DOLAR HOY'
  end

  def test_renders_filter_and_db_stats
    state = state_with_data
    state.filter = 'last 7 d'
    state.db_stats = {
      size_bytes: 2048,
      rows: 1234,
      avg_row_bytes: 40,
      group: :day,
      periods: [
        { label: '2026-12-29', rows: 1440, bytes: 57_600 },
        { label: '2026-12-30', rows: 820, bytes: 32_800 }
      ]
    }
    output = rendered(state, width: 120, height: 32)

    assert_includes output, 'filter: last 7 d'
    assert_includes output, 'DB: 2,0 KB'
    assert_includes output, '1.234 rows'
    assert_includes output, '~40 B/row'
    assert_includes output, 'growth by day'
    assert_includes output, '2026-12-29: 1.440 rows (56,2 KB)'
  end

  def test_renders_month_growth_and_no_storage
    state = state_with_data
    state.db_stats = {
      size_bytes: 2048, rows: 20, avg_row_bytes: 102, group: :month,
      periods: [{ label: '2026-12', rows: 20, bytes: 2040 }]
    }
    output = rendered(state, width: 120, height: 32)
    assert_includes output, 'growth by month'
    assert_includes output, '2026-12: 20 rows (2,0 KB)'

    state.db_stats = nil
    assert_includes rendered(state), 'DB: storage disabled'
  end

  def test_renders_spanish_when_selected
    state = state_with_data
    state.language = :es
    output = rendered(state, width: 120, height: 32)

    assert_includes output, 'Historial · TradingEconomics'
    assert_includes output, '2 muestras'
    assert_includes output, 'mín 3.480'
    assert_includes output, 'Diferencia TRM vs TE'
    assert_includes output, 'cada 5s · ←→ punto · ↑↓ zoom · f rango · a alerta · q salir · r refrescar · s fuente · g día/mes'

    empty = DolarHoy::TUI::State.initial(interval: 5.0, language: :es)
    empty_output = rendered(empty)
    assert_includes empty_output, 'esperando datos...'
    assert_includes empty_output, 'recolectando datos'
  end

  def test_renders_selected_point_and_zoom_window
    state = state_with_data
    state.history[:te] = [3480.0, 3485.0, 3489.55, 3475.0]
    state.history_times[:te] = [
      Time.local(2026, 12, 30, 10, 0),
      Time.local(2026, 12, 30, 10, 15),
      Time.local(2026, 12, 30, 10, 30),
      Time.local(2026, 12, 30, 10, 45)
    ]
    state.selected_index = 1
    state.zoom_level = 1
    output = rendered(state, width: 120, height: 32)

    assert_includes output, 'selected 30/12 10:15:00'
    assert_includes output, '3.485 COP'
    assert_includes output, '2/4'
    assert_includes output, 'zoom ×2'
    assert_includes output, '2 samples'
    assert_includes output, "\e[33m█"
  end

  def test_x_axis_shows_selected_point_time
    state = state_with_data
    state.history[:te] = [3480.0, 3485.0, 3489.55, 3475.0, 3481.0, 3483.0]
    state.history_times[:te] = (0..5).map { |i| Time.local(2026, 12, 30, 10, i * 10) }
    state.selected_index = 2
    state.zoom_level = 0
    output = rendered(state, width: 100, height: 30)

    axis_line = output.lines.find { |line| line.include?('└10:00') }
    refute_nil axis_line
    assert_includes axis_line, '10:20'
  end

  def test_render_is_pure
    view = DolarHoy::TUI::View.new(width: 100, height: 30)
    state = state_with_data

    assert_equal view.render(state), view.render(state)
  end
end

class ScreenTest < Minitest::Test
  def test_draw_uses_crlf_in_raw_mode
    out = StringIO.new
    screen = DolarHoy::TUI::Screen.new(out: out)
    screen.draw("line1\nline2")

    assert_includes out.string, "line1\r\nline2"
  end
end

class AppTest < Minitest::Test
  class FakeScreen
    attr_reader :frames, :frame_sizes, :with_screen_called
    attr_accessor :current_size, :on_read_key

    def initialize(keys)
      @keys = keys
      @frames = []
      @frame_sizes = []
      @with_screen_called = false
      @current_size = [80, 24]
    end

    def with_screen
      @with_screen_called = true
      yield
    end

    def size
      @current_size
    end

    def draw(frame)
      @frames << frame
      @frame_sizes << size
    end

    def read_key(_timeout)
      callback = @on_read_key
      @on_read_key = nil
      callback&.call
      @keys.shift
    end
  end

  class FakeProvider
    def fetch(sources)
      sources.map do |source|
        DolarHoy::RateResult.new(source: source, rate: 3400.0, fetched_at: Time.at(0), error: nil)
      end
    end
  end

  def test_seeds_history_from_repository
    Dir.mktmpdir do |dir|
      repository = DolarHoy::RateRepository.new(File.join(dir, 'rates.sqlite3'))
      repository.save_rate(:te, 3300.0, Time.at(100))
      repository.save_rate(:te, 3350.0, Time.at(200))
      screen = FakeScreen.new(['q'])
      app = DolarHoy::TUI::App.new(
        registry: DolarHoy::SourceRegistry.default,
        provider: FakeProvider.new,
        screen: screen,
        repository: repository
      )

      state = app.run

      assert_equal [3300.0, 3350.0], state.history[:te]
      assert_equal [Time.at(100), Time.at(200)], state.history_times[:te]
      assert_equal [], state.history[:trm]
      repository.close
    end
  end

  def test_loads_db_stats_and_filter
    Dir.mktmpdir do |dir|
      repository = DolarHoy::RateRepository.new(File.join(dir, 'rates.sqlite3'))
      repository.save_rate(:te, 3300.0, Time.utc(2026, 12, 29, 10))
      repository.save_rate(:te, 3350.0, Time.utc(2026, 12, 30, 10))
      screen = FakeScreen.new(['q'])
      app = DolarHoy::TUI::App.new(
        registry: DolarHoy::SourceRegistry.default,
        provider: FakeProvider.new,
        screen: screen,
        repository: repository,
        filter: 'últimos 7 d'
      )

      state = app.run

      assert_equal 'últimos 7 d', state.filter
      assert_equal 2, state.db_stats[:rows]
      assert_equal :day, state.db_stats[:group]
      repository.close
    end
  end

  def test_key_g_switches_growth_stats_to_month
    Dir.mktmpdir do |dir|
      repository = DolarHoy::RateRepository.new(File.join(dir, 'rates.sqlite3'))
      repository.save_rate(:te, 3300.0, Time.utc(2026, 12, 30, 10))
      screen = FakeScreen.new(['g', 'q'])
      app = DolarHoy::TUI::App.new(
        registry: DolarHoy::SourceRegistry.default,
        provider: FakeProvider.new,
        screen: screen,
        repository: repository
      )

      state = app.run

      assert_equal :month, state.growth_group
      assert_equal :month, state.db_stats[:group]
      repository.close
    end
  end

  def test_seeds_history_since_filter
    Dir.mktmpdir do |dir|
      repository = DolarHoy::RateRepository.new(File.join(dir, 'rates.sqlite3'))
      repository.save_rate(:te, 3300.0, Time.at(100))
      repository.save_rate(:te, 3350.0, Time.at(300))
      screen = FakeScreen.new(['q'])
      app = DolarHoy::TUI::App.new(
        registry: DolarHoy::SourceRegistry.default,
        provider: FakeProvider.new,
        screen: screen,
        repository: repository,
        since: Time.at(200)
      )

      state = app.run

      assert_equal [3350.0], state.history[:te]
      repository.close
    end
  end

  def test_redraws_after_terminal_resize
    screen = FakeScreen.new([nil, 'q'])
    screen.on_read_key = lambda do
      screen.current_size = [40, 15]
      Process.kill('WINCH', Process.pid)
    end
    app = DolarHoy::TUI::App.new(
      registry: DolarHoy::SourceRegistry.default,
      provider: FakeProvider.new,
      screen: screen
    )

    state = app.run

    resized_frame = screen.frames.zip(screen.frame_sizes)
                           .find { |_frame, size| size == [40, 15] }
    refute_nil resized_frame
    assert_equal 15, resized_frame.first.lines.size
    assert_includes resized_frame.first, 'DOLAR HOY'
    assert state.quit
  end

  def test_app_uses_selected_language
    screen = FakeScreen.new(['q'])
    app = DolarHoy::TUI::App.new(
      registry: DolarHoy::SourceRegistry.default,
      provider: FakeProvider.new,
      screen: screen,
      language: :es
    )

    state = app.run

    assert_equal :es, state.language
    assert_includes screen.frames.first, 'Historial ·'
  end

  def test_runs_loop_and_quits_on_q
    screen = FakeScreen.new(['q'])
    registry = DolarHoy::SourceRegistry.default
    app = DolarHoy::TUI::App.new(registry: registry, provider: FakeProvider.new, screen: screen)

    state = app.run

    assert screen.with_screen_called
    refute_empty screen.frames
    assert_includes screen.frames.first, 'DOLAR HOY'
    assert state.quit
  end
end


class AlertUpdateTest < Minitest::Test
  def initial
    DolarHoy::TUI::State.initial(interval: 5.0)
  end

  def result(source, rate = nil, error = nil)
    DolarHoy::RateResult.new(source: source, rate: rate, fetched_at: Time.at(0), error: error)
  end

  def key(state, value)
    DolarHoy::TUI::Update.update(state, DolarHoy::TUI::Messages::Key.new(key: value))
  end

  def fetched(state, rates = {})
    results = rates.map { |source, rate| result(source, rate) }
    DolarHoy::TUI::Update.update(state, DolarHoy::TUI::Messages::Fetched.new(results: results))
  end

  def test_initial_alert_defaults
    state = initial

    assert_nil state.alert_threshold
    assert state.alert_armed
    assert_nil state.alert_input
    refute state.alert_invalid
    assert_nil state.alert_notice
  end

  def test_key_a_prompt_saves_threshold_and_ignores_other_shortcuts
    state = key(initial, 'a')
    assert_equal '', state.alert_input

    %w[3 5 0 0].each { |char| state = key(state, char) }
    state = key(state, 's')
    assert_equal '3500', state.alert_input
    assert_equal :te, state.selected

    state = key(state, "\r")
    assert_nil state.alert_input
    assert_in_delta 3500.0, state.alert_threshold, 0.001
    assert state.alert_armed
    refute state.alert_invalid
  end

  def test_alert_prompt_accepts_comma_backspace_and_cancel
    state = key(initial, 'a')
    %w[3 , 5].each { |char| state = key(state, char) }
    state = key(state, "\u007f")
    state = key(state, '5')
    state = key(state, "\r")
    assert_in_delta 3.5, state.alert_threshold, 0.001

    state = key(state, 'a')
    %w[9 9].each { |char| state = key(state, char) }
    state = key(state, "\e")
    assert_nil state.alert_input
    assert_in_delta 3.5, state.alert_threshold, 0.001
  end

  def test_alert_prompt_validates_and_empty_disables
    state = key(initial, 'a')
    %w[1 2 . .].each { |char| state = key(state, char) }
    state = key(state, "\r")
    assert_equal '12..', state.alert_input
    assert state.alert_invalid

    state = key(state, "\u007f")
    state = key(state, "\u007f")
    assert_equal '12', state.alert_input
    refute state.alert_invalid
    state = key(state, "\r")
    assert_in_delta 12.0, state.alert_threshold, 0.001

    state = key(state, 'a')
    state = key(state, "\r")
    assert_nil state.alert_threshold
    assert state.alert_armed
    assert_nil state.alert_input
  end

  def test_alert_fires_only_on_crossing_and_rearms_below_threshold
    state = initial.dup
    state.alert_threshold = 3500.0
    state = fetched(state, te: 3400.0, trm: 3400.0)
    assert state.alert_armed
    assert_nil state.alert_notice

    state = fetched(state, te: 3500.0, trm: 4000.0)
    refute state.alert_armed
    refute_nil state.alert_notice
    assert_equal :te, state.alert_notice.source
    assert_in_delta 3500.0, state.alert_notice.rate, 0.001
    assert_in_delta 3500.0, state.alert_notice.threshold, 0.001

    state = fetched(state, te: 3600.0, trm: 3600.0)
    refute state.alert_armed
    assert_nil state.alert_notice

    state = fetched(state, te: 3400.0, trm: 3400.0)
    assert state.alert_armed
    assert_nil state.alert_notice

    state = fetched(state, te: 3550.0, trm: 3550.0)
    refute state.alert_armed
    refute_nil state.alert_notice
    assert_in_delta 3550.0, state.alert_notice.rate, 0.001

    state = fetched(state, te: nil, trm: 3600.0)
    refute state.alert_armed
    assert_nil state.alert_notice
  end

  def test_alert_uses_selected_source_only
    state = initial.dup
    state.alert_threshold = 3500.0
    state = fetched(state, te: 3400.0, trm: 3400.0)
    state = fetched(state, te: 3410.0, trm: 4000.0)

    assert state.alert_armed
    assert_nil state.alert_notice
  end

  def test_saving_threshold_rearms_alert_and_clears_notice
    state = initial.dup
    state.alert_threshold = 3500.0
    state = fetched(state, te: 3400.0, trm: 3400.0)
    state = fetched(state, te: 3510.0, trm: 3510.0)
    refute state.alert_armed
    refute_nil state.alert_notice

    state = key(state, 'a')
    %w[3 6 0 0].each { |char| state = key(state, char) }
    state = key(state, "\r")
    assert state.alert_armed
    assert_nil state.alert_notice
    assert_in_delta 3600.0, state.alert_threshold, 0.001
  end
end

class AlertViewTest < Minitest::Test
  def render(state)
    DolarHoy::TUI::View.new(width: 120, height: 32).render(state)
  end

  def test_renders_alert_threshold_and_controls
    state = DolarHoy::TUI::State.initial(interval: 5.0, alert_threshold: 3500.0)
    output = render(state)

    assert_includes output, 'f range · a alert · q quit'
    assert_includes output, 'alert ≥ 3.500 COP'
  end

  def test_renders_alert_prompt_and_invalid_state
    state = DolarHoy::TUI::State.initial(interval: 5.0, alert_input: '3499', alert_invalid: true)
    output = render(state)

    assert_includes output, 'alert threshold COP (empty disables): 3499_'
    assert_includes output, 'invalid threshold'
  end

  def test_renders_alert_notice_with_red_header
    state = DolarHoy::TUI::State.initial(interval: 5.0)
    state.alert_notice = DolarHoy::TUI::Messages::AlertNotice.new(
      source: :te, rate: 3510.0, threshold: 3500.0
    )
    output = render(state)

    assert_includes output, 'ALERT: TradingEconomics 3.510 COP ≥ 3.500 COP'
    assert_includes output, "\e[48;5;52m"
  end

  def test_renders_spanish_alert_prompt
    state = DolarHoy::TUI::State.initial(interval: 5.0, language: :es, alert_input: '')
    output = render(state)

    assert_includes output, 'umbral de alerta COP (vacío desactiva): _'
  end
end

class AlertStoreTest < Minitest::Test
  def test_defaults_when_missing_or_malformed
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'alert.json')
      store = DolarHoy::TUI::AlertStore.new(path: path)
      assert_equal({ threshold: nil, armed: true }, store.load)

      File.write(path, '{not-json')
      assert_equal({ threshold: nil, armed: true }, store.load)
    end
  end

  def test_saves_and_loads_threshold_and_armed_state
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'nested', 'alert.json')
      store = DolarHoy::TUI::AlertStore.new(path: path)
      assert store.save(threshold: 3500.0, armed: false)
      assert_equal({ threshold: 3500.0, armed: false }, store.load)

      assert store.save(threshold: nil, armed: false)
      assert_equal({ threshold: nil, armed: true }, store.load)
    end
  end

  def test_in_memory_store_when_path_nil
    store = DolarHoy::TUI::AlertStore.new(path: nil)
    assert_equal({ threshold: nil, armed: true }, store.load)
    assert store.save(threshold: 3500.0, armed: false)
    assert_equal({ threshold: nil, armed: true }, store.load)
  end
end

class AlertAppTest < Minitest::Test
  class FakeScreen
    attr_reader :bells
    attr_accessor :on_read_key

    def initialize(keys)
      @keys = keys
      @bells = 0
    end

    def with_screen
      yield
    end

    def bell
      @bells += 1
    end

    def size
      [80, 24]
    end

    def draw(_frame); end

    def read_key(_timeout)
      callback = @on_read_key
      @on_read_key = nil
      callback&.call
      @keys.shift
    end
  end

  class StaticProvider
    def initialize(rates)
      @rates = rates
    end

    def fetch(sources)
      sources.map do |source|
        DolarHoy::RateResult.new(
          source: source, rate: @rates.fetch(source), fetched_at: Time.at(0), error: nil
        )
      end
    end
  end

  class FakeNotifier
    attr_reader :calls

    def initialize
      @calls = []
    end

    def notify(title:, body:)
      @calls << { title: title, body: body }
    end
  end

  def test_key_a_saves_alert_threshold
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'alert.json')
      store = DolarHoy::TUI::AlertStore.new(path: path)
      screen = FakeScreen.new(['a', '3', '5', '0', '0', "\r", 'q'])
      app = DolarHoy::TUI::App.new(
        registry: DolarHoy::SourceRegistry.default,
        provider: StaticProvider.new(te: 3400.0, trm: 3400.0, google: 3400.0),
        screen: screen,
        alert_store: store,
        notifier: FakeNotifier.new
      )

      state = app.run

      assert_in_delta 3500.0, state.alert_threshold, 0.001
      assert_equal({ threshold: 3500.0, armed: true }, store.load)
    end
  end

  def test_alert_fires_bell_notification_and_persists_disarmed_state
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'alert.json')
      store = DolarHoy::TUI::AlertStore.new(path: path)
      store.save(threshold: 3500.0, armed: true)
      repository = DolarHoy::RateRepository.new(File.join(dir, 'rates.sqlite3'))
      repository.save_rate(:te, 3400.0, Time.at(100))
      notifier = FakeNotifier.new
      screen = FakeScreen.new([nil, 'q'])
      screen.on_read_key = lambda { sleep 0.05 }
      app = DolarHoy::TUI::App.new(
        registry: DolarHoy::SourceRegistry.default,
        provider: StaticProvider.new(te: 3510.0, trm: 3510.0, google: 3510.0),
        screen: screen,
        repository: repository,
        alert_store: store,
        notifier: notifier
      )

      state = app.run

      assert_operator screen.bells, :>=, 1
      assert_equal 1, notifier.calls.size
      assert_equal 'USD/COP alert', notifier.calls.first[:title]
      assert_includes notifier.calls.first[:body], 'TradingEconomics is 3.510 COP'
      refute state.alert_armed
      assert_equal({ threshold: 3500.0, armed: false }, store.load)
      repository.close
    end
  end
end
