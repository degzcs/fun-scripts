require 'minitest/autorun'
require 'stringio'
require 'tmpdir'
require_relative '../dolar-hoy'

class AsyncWorkerTest < Minitest::Test
  class StubRegistry
    attr_reader :fetch_count

    def initialize
      @fetch_count = 0
    end

    def keys
      %i[te trm]
    end

    def fetch_rate(source)
      @fetch_count += 1
      { te: 3500.0, trm: 3400.0 }.fetch(source)
    end
  end

  def test_run_once_persists_all_sources
    Dir.mktmpdir do |dir|
      repository = DolarHoy::RateRepository.new(File.join(dir, 'rates.sqlite3'))
      registry = StubRegistry.new
      worker = DolarHoy::AsyncWorker.new(
        registry: registry, interval: 60.0, repository: repository,
        out: StringIO.new, error_out: StringIO.new
      )

      worker.run_once

      assert_equal 2, repository.count
      assert_equal 2, registry.fetch_count
      repository.close
    end
  end

  def test_run_stops_when_signalled_by_stop
    Dir.mktmpdir do |dir|
      repository = DolarHoy::RateRepository.new(File.join(dir, 'rates.sqlite3'))
      registry = StubRegistry.new
      worker = DolarHoy::AsyncWorker.new(
        registry: registry, interval: 0.01, repository: repository,
        out: StringIO.new, error_out: StringIO.new
      )
      stopper = Thread.new do
        sleep 0.05
        worker.stop!
      end

      worker.run
      stopper.join

      assert_operator registry.fetch_count, :>=, 2
      repository.close
    end
  end

  def test_run_once_logs_fetch_errors_and_continues
    Dir.mktmpdir do |dir|
      repository = DolarHoy::RateRepository.new(File.join(dir, 'rates.sqlite3'))
      registry = Object.new
      def registry.keys = %i[te]
      def registry.fetch_rate(_source) = raise(DolarHoy::HttpError, 'network down')
      errors = StringIO.new
      worker = DolarHoy::AsyncWorker.new(
        registry: registry, repository: repository, out: StringIO.new, error_out: errors
      )

      results = worker.run_once
      assert_equal 1, results.size
      assert_includes errors.string, 'network down'
      assert_equal 0, repository.count
      repository.close
    end
  end
end

class AsyncControlTest < Minitest::Test
  def test_start_writes_pid_and_stop_terminates_process
    Dir.mktmpdir do |dir|
      marker = File.join(dir, 'started')
      script = File.join(dir, 'fake_worker.rb')
      File.write(script, "File.write(#{marker.inspect}, 'started')\nsleep 60\n")
      control = DolarHoy::AsyncControl.new(
        pid_path: File.join(dir, 'dolarhoy.pid'),
        log_path: File.join(dir, 'dolarhoy.log'),
        entrypoint: script
      )

      pid = control.start
      assert_operator pid, :>, 0
      assert_equal pid, control.running_pid
      wait_until(2.0) { File.exist?(marker) }

      assert control.stop
      assert_nil control.running_pid
      refute File.exist?(control.pid_path)
    ensure
      control&.stop if control&.running_pid
    end
  end

  def test_stale_pid_file_is_removed
    Dir.mktmpdir do |dir|
      pid_path = File.join(dir, 'dolarhoy.pid')
      File.write(pid_path, "99999999\n")
      control = DolarHoy::AsyncControl.new(pid_path: pid_path)

      assert_nil control.running_pid
      refute File.exist?(pid_path)
    end
  end

  def test_running_pid_ignores_invalid_contents
    Dir.mktmpdir do |dir|
      pid_path = File.join(dir, 'dolarhoy.pid')
      File.write(pid_path, "not-a-pid\n")
      control = DolarHoy::AsyncControl.new(pid_path: pid_path)

      assert_nil control.running_pid
      refute File.exist?(pid_path)
    end
  end

  def wait_until(timeout)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
    until yield
      raise 'timed out waiting for condition' if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline

      sleep 0.02
    end
  end
end

class AsyncCliTest < Minitest::Test
  class FakeControl
    attr_reader :started_args, :stop_called

    def initialize(running_pid: nil)
      @running_pid = running_pid
      @stop_called = false
    end

    def running_pid
      @running_pid
    end

    def start(args:)
      @started_args = args
      @running_pid = 4242
      4242
    end

    def stop
      @stop_called = true
      @running_pid = nil
      true
    end
  end

  def run_cli(args, control)
    out = StringIO.new
    DolarHoy::CLI.new(registry: DolarHoy::SourceRegistry.default, out: out, async_control: control).run(args)
    out.string.lines.map(&:chomp)
  end

  def test_async_start_spawns_worker_with_interval_and_db
    control = FakeControl.new
    output = run_cli(['--async-start', '--interval', '30', '--db', '/tmp/test-dolarhoy.sqlite3'], control)

    assert_equal ['--async-worker', '--interval', '30.0', '--db', '/tmp/test-dolarhoy.sqlite3'],
                 control.started_args
    assert_includes output.first, 'Async started'
    assert_includes output.first, 'pid 4242'
  end

  def test_async_start_defaults_to_five_minutes
    control = FakeControl.new
    run_cli(['--async-start', '--db', '/tmp/test-dolarhoy.sqlite3'], control)

    assert_equal '300.0', control.started_args[2]
  end

  def test_async_start_reports_already_running
    control = FakeControl.new(running_pid: 1234)
    output = run_cli(['--async-start'], control)

    assert_nil control.started_args
    assert_includes output.first, 'already running'
    assert_includes output.first, '1234'
  end

  def test_async_start_requires_storage
    control = FakeControl.new
    output = run_cli(['--async-start', '--no-store'], control)

    assert_nil control.started_args
    assert_includes output.first, 'requires storage'
  end

  def test_async_stop_stops_running_process
    control = FakeControl.new(running_pid: 4321)
    output = run_cli(['--async-stop'], control)

    assert control.stop_called
    assert_includes output.first, 'Async stopped'
    assert_includes output.first, '4321'
  end

  def test_async_stop_when_not_running
    control = FakeControl.new
    output = run_cli(['--async-stop'], control)

    refute control.stop_called
    assert_includes output.first, 'not running'
  end

  def test_async_start_and_stop_are_mutually_exclusive
    control = FakeControl.new
    output = run_cli(['--async-start', '--async-stop'], control)

    assert_nil control.started_args
    refute control.stop_called
    assert_includes output.first, 'either --async-start or --async-stop'
  end
end
