require 'minitest/autorun'
require 'tmpdir'
require 'fileutils'
require 'stringio'
require_relative '../dolar-hoy'

class RateRepositoryTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir
    @path = File.join(@dir, 'nested', 'rates.sqlite3')
    @repo = DolarHoy::RateRepository.new(@path)
  end

  def teardown
    @repo.close
    FileUtils.remove_entry(@dir)
  end

  def result(source, rate = nil, error = nil, at = Time.now)
    DolarHoy::RateResult.new(source: source, rate: rate, fetched_at: at, error: error)
  end

  def test_creates_db_file_and_parent_directory
    assert File.exist?(@path)
  end

  def test_save_results_skips_errors
    @repo.save_results([result(:te, 3489.55, nil, Time.now - 60), result(:trm, nil, 'boom', Time.now - 60)])

    assert_equal 1, @repo.count
    assert_equal 1, @repo.count(:te)
    assert_equal 0, @repo.count(:trm)
  end

  def test_history_is_chronological_and_limited
    @repo.save_rate(:te, 1.0, Time.at(100))
    @repo.save_rate(:te, 2.0, Time.at(200))
    @repo.save_rate(:te, 3.0, Time.at(300))
    @repo.save_rate(:trm, 9.0, Time.at(400))

    assert_equal [1.0, 2.0, 3.0], @repo.history(:te)
    assert_equal [2.0, 3.0], @repo.history(:te, limit: 2)
    assert_equal [9.0], @repo.history(:trm)
  end

  def test_history_since_filter
    @repo.save_rate(:te, 1.0, Time.at(100))
    @repo.save_rate(:te, 2.0, Time.at(200))
    @repo.save_rate(:te, 3.0, Time.at(300))

    assert_equal [2.0, 3.0], @repo.history(:te, since: Time.at(150))
    assert_equal [3.0], @repo.history(:te, since: Time.at(250))
    assert_equal [], @repo.history(:te, since: Time.at(400))
  end

  def test_duplicate_source_and_timestamp_is_ignored
    @repo.save_rate(:te, 3489.55, Time.at(100))
    @repo.save_rate(:te, 9999.0, Time.at(100))

    assert_equal 1, @repo.count(:te)
    assert_equal [3489.55], @repo.history(:te)
  end

  def test_latest_returns_most_recent_rate
    @repo.save_rate(:te, 3400.0, Time.at(100))
    @repo.save_rate(:te, 3500.0, Time.at(200))
    latest = @repo.latest(:te)

    assert_in_delta 3500.0, latest.rate, 0.001
    assert_equal Time.at(200), latest.fetched_at
    assert latest.ok?
  end

  def test_latest_returns_nil_when_empty
    assert_nil @repo.latest(:te)
  end

  def test_history_series_returns_rates_with_timestamps
    @repo.save_rate(:te, 3300.0, Time.utc(2026, 1, 1, 10))
    @repo.save_rate(:te, 3350.0, Time.utc(2026, 1, 1, 11))

    series = @repo.history_series(:te)

    assert_equal [3300.0, 3350.0], series.map(&:first)
    assert_equal [Time.utc(2026, 1, 1, 10), Time.utc(2026, 1, 1, 11)], series.map(&:last)
    assert_equal [3300.0, 3350.0], @repo.history(:te)
  end

  def test_stats_groups_by_day
    @repo.save_rate(:te, 1.0, Time.utc(2026, 12, 29, 10))
    @repo.save_rate(:te, 2.0, Time.utc(2026, 12, 30, 10))
    @repo.save_rate(:trm, 3.0, Time.utc(2026, 12, 30, 11))
    stats = @repo.stats(group: :day, periods: 7)

    assert_equal :day, stats[:group]
    assert_equal 3, stats[:rows]
    assert stats[:size_bytes].positive?
    assert stats[:avg_row_bytes].positive?
    assert_equal %w[2026-12-29 2026-12-30], stats[:periods].map { |period| period[:label] }
    assert_equal [1, 2], stats[:periods].map { |period| period[:rows] }
    assert stats[:periods].all? { |period| period[:bytes].positive? }
  end

  def test_stats_groups_by_month
    @repo.save_rate(:te, 1.0, Time.utc(2025, 12, 29, 10))
    @repo.save_rate(:te, 2.0, Time.utc(2026, 1, 5, 10))
    @repo.save_rate(:te, 3.0, Time.utc(2026, 1, 6, 10))
    stats = @repo.stats(group: :month, periods: 6)

    assert_equal :month, stats[:group]
    assert_equal %w[2025-12 2026-01], stats[:periods].map { |period| period[:label] }
    assert_equal [1, 2], stats[:periods].map { |period| period[:rows] }
  end

  def test_prunes_rows_older_than_100_days_on_save_results
    now = Time.now
    @repo.save_rate(:te, 1.0, now - (101 * 86_400))
    @repo.save_rate(:te, 2.0, now - (99 * 86_400))
    assert_equal 2, @repo.count(:te)

    @repo.save_results([result(:trm, 3.0, nil, now)])

    assert_equal 1, @repo.count(:te)
    assert_equal [2.0], @repo.history(:te)
    assert_equal 1, @repo.count(:trm)
  end

  def test_prunes_rows_older_than_100_days_on_open
    now = Time.now
    @repo.save_rate(:te, 1.0, now - (101 * 86_400))
    @repo.save_rate(:te, 2.0, now - (99 * 86_400))
    @repo.close
    @repo = DolarHoy::RateRepository.new(@path)

    assert_equal [2.0], @repo.history(:te)
  end

  def test_stats_empty_database
    stats = @repo.stats

    assert_equal 0, stats[:rows]
    assert_equal [], stats[:periods]
    assert_equal 0, stats[:avg_row_bytes]
  end
end

class PersistingProviderTest < Minitest::Test
  class FakeRepo
    attr_reader :saved

    def initialize
      @saved = []
    end

    def save_results(results)
      @saved << results
    end
  end

  class FixedProvider
    def fetch(sources)
      sources.map do |source|
        DolarHoy::RateResult.new(source: source, rate: 3400.0, fetched_at: Time.at(0), error: nil)
      end
    end
  end

  def test_saves_results_after_fetch
    repo = FakeRepo.new
    provider = DolarHoy::PersistingProvider.new(FixedProvider.new, repo)
    results = provider.fetch(%i[te trm])

    assert_equal 2, results.size
    assert_equal [results], repo.saved
  end
end

class RepositoryCliTest < Minitest::Test
  TE_URL = DolarHoy::TradingEconomicsScraper::URL
  TRM_URL = DolarHoy::TrmScraper::URL

  TE_HTML = <<~HTML
    <html><head></head><body>
      <div class="table-responsive"><table>
        <tr><th></th><th>Actual</th></tr>
        <tr><td></td><td>3489.55</td></tr>
      </table></div>
    </body></html>
  HTML

  TRM_JSON = '[{"valor":"3419.64"}]'

  class FakeHttp
    def initialize(responses)
      @responses = responses
    end

    def get(url, accept: nil, user_agent: nil)
      @responses.fetch(url)
    end
  end

  def fake_http
    FakeHttp.new(TE_URL => TE_HTML, TRM_URL => TRM_JSON)
  end

  def test_once_with_db_saves_rate
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'rates.sqlite3')
      out = StringIO.new
      registry = DolarHoy::SourceRegistry.default(http: fake_http)
      DolarHoy::CLI.new(registry: registry, out: out).run(['--once', '--db', path])

      assert_equal ['💵 1 USD ≈ 3.489,55 COP'], out.string.lines.map(&:chomp)
      repository = DolarHoy::RateRepository.new(path)
      assert_equal 1, repository.count(:te)
      assert_in_delta 3489.55, repository.history(:te).last, 0.001
      repository.close
    end
  end

  def test_tui_factory_receives_repository
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'rates.sqlite3')
      captured = nil
      fake_tui = Struct.new(:run) do
        def run
          :ok
        end
      end.new
      factory = lambda do |_opts, repository|
        captured = repository
        fake_tui
      end
      registry = DolarHoy::SourceRegistry.default(http: fake_http)
      DolarHoy::CLI.new(registry: registry, out: StringIO.new, tui_factory: factory).run(['--db', path])

      assert_instance_of DolarHoy::RateRepository, captured
    end
  end

  def test_storage_is_enabled_by_default_via_env_path
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'rates.sqlite3')
      with_env('DOLARHOY_DB' => path) do
        out = StringIO.new
        registry = DolarHoy::SourceRegistry.default(http: fake_http)
        DolarHoy::CLI.new(registry: registry, out: out).run(['--once'])
      end

      repository = DolarHoy::RateRepository.new(path)
      assert_equal 1, repository.count(:te)
      repository.close
    end
  end

  def test_no_store_disables_storage_even_with_env_path
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'rates.sqlite3')
      with_env('DOLARHOY_DB' => path) do
        out = StringIO.new
        registry = DolarHoy::SourceRegistry.default(http: fake_http)
        DolarHoy::CLI.new(registry: registry, out: out).run(['--once', '--no-store'])
      end

      refute File.exist?(path)
    end
  end

  def with_env(values)
    previous = values.keys.to_h { |key| [key, ENV[key]] }
    values.each { |key, value| ENV[key] = value }
    yield
  ensure
    previous.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
  end

  def test_invalid_db_path_reports_error
    Dir.mktmpdir do |dir|
      # a directory where the DB file should be makes SQLite open fail
      path = File.join(dir, 'blocked')
      Dir.mkdir(path)
      out = StringIO.new
      registry = DolarHoy::SourceRegistry.default(http: fake_http)
      DolarHoy::CLI.new(registry: registry, out: out).run(['--once', '--db', path])

      assert_match(/\A❌ DB error: /, out.string)
    end
  end
end
