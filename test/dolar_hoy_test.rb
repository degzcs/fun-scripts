require 'minitest/autorun'
require 'stringio'
require_relative '../dolar-hoy'

class FakeHttp
  attr_reader :requests, :user_agents

  def initialize(responses)
    @responses = responses
    @requests = []
    @user_agents = []
  end

  def get(url, accept: nil, user_agent: nil)
    @requests << [url, accept]
    @user_agents << user_agent
    response = @responses.fetch(url)
    raise response if response.is_a?(Exception)

    response
  end
end

class DolarHoyTestCase < Minitest::Test
  TE_URL = DolarHoy::TradingEconomicsScraper::URL
  TRM_URL = DolarHoy::TrmScraper::URL
  GOOGLE_URL = DolarHoy::GoogleFinanceScraper::URL

  TE_HTML = <<~HTML
    <html>
      <head>
        <meta name="description" content="The USD/COP exchange rate rose to 3,483.5600 on December 30, 2026, up 1.68%.">
      </head>
      <body>
        <div class="table-responsive">
          <table>
            <tr><th></th><th>Actual</th><th>Previous</th></tr>
            <tr><td></td><td>3489.55</td><td>3426.03</td></tr>
          </table>
        </div>
      </body>
    </html>
  HTML

  TE_META_ONLY_HTML = <<~HTML
    <html>
      <head>
        <meta name="description" content="The USD/COP exchange rate rose to 3,483.5600 on December 30, 2026, up 1.68%.">
      </head>
      <body></body>
    </html>
  HTML

  TE_NO_RATE_HTML = '<html><head></head><body></body></html>'

  TRM_JSON = '[{"valor":"3419.64","unidad":"COP","vigenciadesde":"2026-12-30T00:00:00.000"}]'

  GOOGLE_HTML = <<~HTML
    <html><body>
      <div class="N6SYTe"><span jsname="Pdsbrc"><span>3,479.2532</span></span></div>
    </body></html>
  HTML

  GOOGLE_NO_RATE_HTML = '<html><body><div id="verification">Verifying...</div></body></html>'

  def build_http(te_body: TE_HTML, trm_body: TRM_JSON, google_body: GOOGLE_HTML)
    FakeHttp.new(TE_URL => te_body, TRM_URL => trm_body, GOOGLE_URL => google_body)
  end

  def run_cli(args, http: build_http)
    out = StringIO.new
    registry = DolarHoy::SourceRegistry.default(http: http)
    args = ['--no-store', *args] unless args.any? { |arg| %w[--db --store --no-store].include?(arg) }
    DolarHoy::CLI.new(registry: registry, out: out).run(args)
    out.string.lines.map(&:chomp)
  end
end

class TradingEconomicsScraperTest < DolarHoyTestCase
  def test_parses_rate_from_actual_cell
    scraper = DolarHoy::TradingEconomicsScraper.new(http: build_http)

    assert_in_delta 3489.55, scraper.fetch, 0.001
  end

  def test_parses_usdcop_row_when_crosses_table_has_multiple_rows
    body = <<~HTML
      <html><body><div class="table-responsive"><table>
        <thead><tr><th>Crosses</th><th>Price</th></tr></thead>
        <tr data-symbol="USDCOP:CUR"><td>USDCOP</td><td id="p">3,481.4000</td></tr>
        <tr data-symbol="EURCOP:CUR"><td>EURCOP</td><td id="p">3,683.3464</td></tr>
      </table></div></body></html>
    HTML
    scraper = DolarHoy::TradingEconomicsScraper.new(http: build_http(te_body: body))

    assert_in_delta 3481.4, scraper.fetch, 0.001
  end

  def test_falls_back_to_meta_description
    scraper = DolarHoy::TradingEconomicsScraper.new(http: build_http(te_body: TE_META_ONLY_HTML))

    assert_in_delta 3483.56, scraper.fetch, 0.001
  end

  def test_raises_parse_error_when_rate_missing
    scraper = DolarHoy::TradingEconomicsScraper.new(http: build_http(te_body: TE_NO_RATE_HTML))

    error = assert_raises(DolarHoy::ParseError) { scraper.fetch }
    assert_equal 'Could not parse the USD/COP rate', error.message
  end

  def test_label
    assert_equal 'TradingEconomics', DolarHoy::TradingEconomicsScraper.label
  end
end

class TrmScraperTest < DolarHoyTestCase
  def test_parses_trm_value
    scraper = DolarHoy::TrmScraper.new(http: build_http)

    assert_in_delta 3419.64, scraper.fetch, 0.001
  end

  def test_requests_json_accept_header
    http = build_http
    DolarHoy::TrmScraper.new(http: http).fetch

    assert_equal [[TRM_URL, 'application/json']], http.requests
  end

  def test_raises_parse_error_on_invalid_json
    scraper = DolarHoy::TrmScraper.new(http: build_http(trm_body: 'not json'))

    assert_raises(DolarHoy::ParseError) { scraper.fetch }
  end

  def test_raises_parse_error_when_value_missing
    scraper = DolarHoy::TrmScraper.new(http: build_http(trm_body: '[{}]'))

    assert_raises(DolarHoy::ParseError) { scraper.fetch }
  end

  def test_label
    assert_equal 'TRM', DolarHoy::TrmScraper.label
  end
end

class GoogleFinanceScraperTest < DolarHoyTestCase
  def test_parses_google_finance_price
    scraper = DolarHoy::GoogleFinanceScraper.new(http: build_http)

    assert_in_delta 3479.2532, scraper.fetch, 0.0001
  end

  def test_requests_googlebot_user_agent
    http = build_http
    DolarHoy::GoogleFinanceScraper.new(http: http).fetch

    assert_equal [DolarHoy::GoogleFinanceScraper::USER_AGENT], http.user_agents
  end

  def test_falls_back_to_data_last_price
    body = '<html><body><div data-last-price="3481.4"></div></body></html>'
    scraper = DolarHoy::GoogleFinanceScraper.new(http: build_http(google_body: body))

    assert_in_delta 3481.4, scraper.fetch, 0.001
  end

  def test_raises_parse_error_when_price_missing
    scraper = DolarHoy::GoogleFinanceScraper.new(http: build_http(google_body: GOOGLE_NO_RATE_HTML))

    assert_raises(DolarHoy::ParseError) { scraper.fetch }
  end

  def test_label
    assert_equal 'Google', DolarHoy::GoogleFinanceScraper.label
  end
end

class StaticRateTest < DolarHoyTestCase
  def test_fetch_returns_configured_rate
    assert_equal 3500.0, DolarHoy::StaticRate.new(3500.0).fetch
  end
end

class SourceRegistryTest < DolarHoyTestCase
  def test_default_registers_te_trm_and_google
    registry = DolarHoy::SourceRegistry.default(http: build_http)

    assert_equal %i[te trm google], registry.keys
    assert_equal 'TradingEconomics', registry.label_for(:te)
    assert_equal 'TRM', registry.label_for(:trm)
    assert_equal 'Google', registry.label_for(:google)
  end

  def test_fetch_rate_delegates_to_scraper
    registry = DolarHoy::SourceRegistry.default(http: build_http)

    assert_in_delta 3419.64, registry.fetch_rate(:trm), 0.001
  end

  def test_unknown_source_raises
    registry = DolarHoy::SourceRegistry.default(http: build_http)

    error = assert_raises(DolarHoy::UnknownSourceError) { registry.fetch_rate(:foo) }
    assert_equal 'Unknown source: foo', error.message
  end

  def test_registering_a_new_source_is_easy
    custom = Class.new(DolarHoy::RateScraper) do
      def self.label = 'Custom'

      def fetch = 4000.0
    end

    registry = DolarHoy::SourceRegistry.default(http: build_http).register(:custom, custom)

    assert_equal 4000.0, registry.fetch_rate(:custom)
    assert_equal 'Custom', registry.label_for(:custom)
    assert_includes registry.compare_keys, :custom
  end
end

class CliTest < DolarHoyTestCase
  def test_once_prints_rate
    assert_equal ['💵 1 USD ≈ 3.489,55 COP'], run_cli(['--once'])
  end

  def test_no_args_launches_tui
    calls = []
    tui = Struct.new(:run) do
      def run
        :ran
      end
    end
    fake_cli = DolarHoy::CLI.new(
      registry: DolarHoy::SourceRegistry.default(http: build_http),
      out: StringIO.new,
      tui_factory: lambda do |opts, _repository|
        calls << opts[:interval]
        tui.new
      end
    )
    fake_cli.run(['--no-store'])

    assert_equal [300.0], calls
  end

  def test_interval_alone_launches_tui
    calls = []
    tui = Struct.new(:run) do
      def run
        :ran
      end
    end
    fake_cli = DolarHoy::CLI.new(
      registry: DolarHoy::SourceRegistry.default(http: build_http),
      out: StringIO.new,
      tui_factory: lambda do |opts, _repository|
        calls << opts[:interval]
        tui.new
      end
    )
    fake_cli.run(['--interval', '2', '--no-store'])

    assert_equal [2.0], calls
  end

  def test_zero_interval_is_rejected
    assert_match(/\A❌ /, run_cli(['--tui', '--interval', '0']).first)
  end

  def test_spanish_option_is_passed_to_tui
    captured = nil
    fake_tui = Struct.new(:run) do
      def run
        :ok
      end
    end.new
    cli = DolarHoy::CLI.new(
      registry: DolarHoy::SourceRegistry.default(http: build_http),
      out: StringIO.new,
      tui_factory: lambda do |opts, _repository|
        captured = opts
        fake_tui
      end
    )
    cli.run(['--spanish', '--no-store'])

    assert_equal :es, captured[:language]
  end

  def test_default_language_is_english
    captured = nil
    fake_tui = Struct.new(:run) do
      def run
        :ok
      end
    end.new
    cli = DolarHoy::CLI.new(
      registry: DolarHoy::SourceRegistry.default(http: build_http),
      out: StringIO.new,
      tui_factory: lambda do |opts, _repository|
        captured = opts
        fake_tui
      end
    )
    cli.run(['--no-store'])

    assert_equal :en, captured[:language]
  end

  def test_hours_option_is_passed_to_tui
    captured = nil
    fake_tui = Struct.new(:run) do
      def run
        :ok
      end
    end.new
    cli = DolarHoy::CLI.new(
      registry: DolarHoy::SourceRegistry.default(http: build_http),
      out: StringIO.new,
      tui_factory: lambda do |opts, _repository|
        captured = opts
        fake_tui
      end
    )
    cli.run(['--hours', '6', '--no-store'])

    assert_equal 6.0, captured[:hours]
    assert_nil captured[:days]
  end

  def test_hours_and_days_cannot_be_combined
    assert_equal ['❌ use either --hours or --days'], run_cli(['--hours', '1', '--days', '1'])
  end

  def test_hours_must_be_positive
    assert_equal ['❌ --hours must be positive'], run_cli(['--hours', '0'])
  end

  def test_days_must_be_positive
    assert_equal ['❌ --days must be positive'], run_cli(['--days', '-1'])
  end

  def test_usd_conversion
    assert_equal ['1 USD ≈ 3.489,55 COP'], run_cli(['--usd', '1'])
  end

  def test_usd_conversion_with_decimals
    assert_equal ['1.5 USD ≈ 5.234,32 COP'], run_cli(['--usd', '1.5'])
  end

  def test_cop_conversion
    assert_equal ['1 COP ≈ 0.0003 USD'], run_cli(['--cop', '1'])
  end

  def test_cop_conversion_formats_amount_and_exact_usd
    assert_equal ['3.489,55 COP ≈ 1 USD'], run_cli(['--cop', '3489.55'])
  end

  def test_source_trm
    assert_equal ['1 USD ≈ 3.419,64 COP'], run_cli(['--usd', '1', '--source', 'trm'])
  end

  def test_source_google
    assert_equal ['1 USD ≈ 3.479,25 COP'], run_cli(['--usd', '1', '--source', 'google'])
  end

  def test_compare_google
    expected = [
      'TRM (official): 1 USD ≈ 3.419,64 COP',
      'Google: 1 USD ≈ 3.479,25 COP',
      'Difference: 59,61 COP (+1,74%)'
    ]

    assert_equal expected, run_cli(['--compare', 'google'])
  end

  def test_cop_with_source_trm
    assert_equal ['3.419,64 COP ≈ 1 USD'], run_cli(['--cop', '3419.64', '--source', 'trm'])
  end

  def test_compare_te
    expected = [
      'TRM (official): 1 USD ≈ 3.419,64 COP',
      'TradingEconomics: 1 USD ≈ 3.489,55 COP',
      'Difference: 69,91 COP (+2,04%)'
    ]

    assert_equal expected, run_cli(['--compare', 'te'])
  end

  def test_compare_te_with_usd
    expected = [
      'TRM (official): 1 USD ≈ 3.419,64 COP',
      'TradingEconomics: 1 USD ≈ 3.489,55 COP',
      'Difference: 69,91 COP (+2,04%)',
      '1 USD with TRM ≈ 3.419,64 COP',
      '1 USD with TradingEconomics ≈ 3.489,55 COP',
      'Difference: 69,91 COP'
    ]

    assert_equal expected, run_cli(['--compare', 'te', '--usd', '1'])
  end

  def test_compare_te_with_cop
    expected = [
      'TRM (official): 1 USD ≈ 3.419,64 COP',
      'TradingEconomics: 1 USD ≈ 3.489,55 COP',
      'Difference: 69,91 COP (+2,04%)',
      '3.419,64 COP with TRM ≈ 1 USD',
      '3.419,64 COP with TradingEconomics ≈ 0.98 USD',
      'Difference: -0.02 USD'
    ]

    assert_equal expected, run_cli(['--compare', 'te', '--cop', '3419.64'])
  end

  def test_spanish_option_uses_spanish_compare_output
    expected = [
      'TRM (oficial): 1 USD ≈ 3.419,64 COP',
      'TradingEconomics: 1 USD ≈ 3.489,55 COP',
      'Diferencia: 69,91 COP (+2,04%)'
    ]

    assert_equal expected, run_cli(['--compare', 'te', '--spanish'])
  end

  def test_manual_rate_without_compare_is_rejected
    assert_equal ['❌ --rate requires --compare'], run_cli(['--rate', '3500'])
  end

  def test_compare_with_manual_rate_does_not_use_trm
    http = FakeHttp.new(TE_URL => TE_HTML)
    expected = [
      'Reference (manual): 1 USD ≈ 3.500 COP',
      'TradingEconomics: 1 USD ≈ 3.489,55 COP',
      'Difference: -10,45 COP (-0,30%)'
    ]

    assert_equal expected, run_cli(['--compare', 'te', '--rate', '3500'], http: http)
  end

  def test_compare_with_manual_rate_and_usd
    http = FakeHttp.new(TE_URL => TE_HTML)
    expected = [
      'Reference (manual): 1 USD ≈ 3.500 COP',
      'TradingEconomics: 1 USD ≈ 3.489,55 COP',
      'Difference: -10,45 COP (-0,30%)',
      '1 USD with Reference (manual) ≈ 3.500 COP',
      '1 USD with TradingEconomics ≈ 3.489,55 COP',
      'Difference: -10,45 COP'
    ]

    assert_equal expected, run_cli(['--compare', 'te', '--rate', '3500', '--usd', '1'], http: http)
  end

  def test_compare_with_manual_rate_and_cop
    http = FakeHttp.new(TE_URL => TE_HTML)
    expected = [
      'Reference (manual): 1 USD ≈ 3.500 COP',
      'TradingEconomics: 1 USD ≈ 3.489,55 COP',
      'Difference: -10,45 COP (-0,30%)',
      '3.500 COP with Reference (manual) ≈ 1 USD',
      '3.500 COP with TradingEconomics ≈ 1.003 USD',
      'Difference: 0.003 USD'
    ]

    assert_equal expected, run_cli(['--compare', 'te', '--rate', '3500', '--cop', '3500'], http: http)
  end

  def test_http_error_is_reported
    http = FakeHttp.new(TE_URL => DolarHoy::HttpError.new('Request failed with HTTP 403'), TRM_URL => TRM_JSON)

    assert_equal ['❌ Request failed with HTTP 403'], run_cli(['--usd', '1'], http: http)
  end

  def test_parse_error_is_reported
    http = build_http(te_body: TE_NO_RATE_HTML)

    assert_equal ['❌ Could not parse the USD/COP rate'], run_cli(['--usd', '1'], http: http)
  end

  def test_compare_stops_if_trm_fails
    http = FakeHttp.new(TE_URL => TE_HTML, TRM_URL => DolarHoy::HttpError.new('Request failed with HTTP 500'))

    assert_equal ['❌ Request failed with HTTP 500'], run_cli(['--compare', 'te'], http: http)
  end

  def test_compare_stops_if_other_source_fails
    http = FakeHttp.new(TE_URL => DolarHoy::HttpError.new('Request failed with HTTP 500'), TRM_URL => TRM_JSON)

    assert_equal ['❌ Request failed with HTTP 500'], run_cli(['--compare', 'te'], http: http)
  end

  def test_invalid_source_is_rejected
    lines = run_cli(['--usd', '1', '--source', 'foo'])

    assert_equal 1, lines.size
    assert_match(/\A❌ invalid argument: --source foo\z/, lines.first)
  end

  def test_compare_trm_without_rate_is_rejected
    assert_equal ['❌ --compare trm requires --rate'], run_cli(['--compare', 'trm'])
  end

  def test_compare_trm_with_manual_rate_and_usd
    http = FakeHttp.new(TE_URL => TE_HTML, TRM_URL => TRM_JSON)
    expected = [
      'Reference (manual): 1 USD ≈ 3.500 COP',
      'TRM: 1 USD ≈ 3.419,64 COP',
      'Difference: -80,36 COP (-2,30%)',
      '8100 USD with Reference (manual) ≈ 28.350.000 COP',
      '8100 USD with TRM ≈ 27.699.084 COP',
      'Difference: -650.916 COP'
    ]

    assert_equal expected, run_cli(['--compare', 'trm', '--usd', '8100', '--rate', '3500'], http: http)
  end

  def test_custom_registered_source_works_end_to_end
    custom = Class.new(DolarHoy::RateScraper) do
      def self.label = 'Custom'

      def fetch = 4000.0
    end
    out = StringIO.new
    registry = DolarHoy::SourceRegistry.default(http: build_http).register(:custom, custom)
    DolarHoy::CLI.new(registry: registry, out: out).run(['--usd', '1', '--source', 'custom', '--no-store'])

    assert_equal '1 USD ≈ 4.000 COP', out.string.chomp
  end
end
