require 'minitest/autorun'
require 'stringio'
require_relative '../dolar-hoy'

class OpsHealthTest < Minitest::Test
  class StubControl
    def initialize(pid)
      @pid = pid
    end

    def running_pid
      @pid
    end
  end

  class StubInspector
    def initialize(stats)
      @stats = stats
    end

    def stats(_pid)
      @stats
    end
  end

  def build_health(pid, stats)
    out = StringIO.new
    health = DolarHoy::Ops::Health.new(
      control: StubControl.new(pid), inspector: StubInspector.new(stats), out: out
    )
    [health, out]
  end

  def test_reports_running_worker
    health, out = build_health(4242, {
                                 rss_mb: 32.5, cpu_percent: 0.2, elapsed: '01:20', command: 'ruby dolar-hoy.rb'
                               })

    health.report
    output = out.string

    assert_includes output, 'Async worker: running'
    assert_includes output, 'PID: 4242'
    assert_includes output, 'Uptime: 01:20'
    assert_includes output, 'Memory (RSS): 32.5 MB'
    assert_includes output, 'CPU: 0.2%'
    assert_includes output, 'Command: ruby dolar-hoy.rb'
    assert_includes output, 'No resource warnings'
  end

  def test_warns_on_high_memory_and_cpu
    health, out = build_health(4242, {
                                 rss_mb: 180.0, cpu_percent: 75.5, elapsed: '10:00', command: 'ruby'
                               })

    health.report
    output = out.string

    assert_includes output, 'High memory usage: 180.0 MB'
    assert_includes output, 'warning threshold 150 MB'
    assert_includes output, 'High CPU usage: 75.5%'
    assert_includes output, 'warning threshold 50%'
    refute_includes output, 'No resource warnings'
  end

  def test_reports_not_running
    health, out = build_health(nil, nil)

    health.report

    assert_includes out.string, 'Async worker: not running'
    assert_includes out.string, 'dolarhoy --async-start'
  end

  def test_reports_missing_process
    health, out = build_health(1234, nil)

    health.report

    assert_includes out.string, 'pid 1234 not found'
    assert_includes out.string, 'stale pid file'
  end

  def test_process_inspector_reads_current_process
    stats = DolarHoy::Ops::ProcessInspector.new.stats(Process.pid)

    refute_nil stats
    assert_operator stats[:rss_mb], :>, 0
    assert_operator stats[:cpu_percent], :>=, 0
    refute_empty stats[:elapsed]
  end
end

class OpsHealthCliTest < Minitest::Test
  class FakeHealth
    attr_reader :report_called

    def initialize
      @report_called = false
    end

    def report
      @report_called = true
    end
  end

  class FakeControl
    def running_pid
      nil
    end
  end

  def run_cli(args, health)
    out = StringIO.new
    DolarHoy::CLI.new(
      registry: DolarHoy::SourceRegistry.default,
      out: out,
      async_control: FakeControl.new,
      health_check: health
    ).run(args)
    out.string.lines.map(&:chomp)
  end

  def test_info_runs_health_report
    health = FakeHealth.new
    run_cli(['--info'], health)

    assert health.report_called
  end

  def test_info_rejects_async_actions
    health = FakeHealth.new
    output = run_cli(['--info', '--async-start'], health)

    refute health.report_called
    assert_includes output.first, 'cannot be combined'
  end
end
