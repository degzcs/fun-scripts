require 'fileutils'
require 'rbconfig'

module DolarHoy
  class AsyncControl
    DEFAULT_ENTRYPOINT = File.expand_path('../../dolar-hoy.rb', __dir__)

    attr_reader :pid_path, :log_path

    def initialize(pid_path:, log_path: nil, ruby: RbConfig.ruby, entrypoint: DEFAULT_ENTRYPOINT)
      @pid_path = pid_path
      @log_path = log_path || "#{pid_path}.log"
      @ruby = ruby
      @entrypoint = entrypoint
    end

    def running_pid
      return nil unless File.exist?(@pid_path)

      pid = File.read(@pid_path).strip
      return cleanup_stale_pid unless pid.match?(/\A\d+\z/)

      pid = pid.to_i
      return cleanup_stale_pid if pid <= 0

      Process.kill(0, pid)
      pid
    rescue Errno::ESRCH, Errno::ENOENT
      cleanup_stale_pid
    end

    def start(args: [])
      existing = running_pid
      return existing if existing

      prepare_directories
      File.open(@log_path, 'a') do |log|
        pid = Process.spawn(@ruby, @entrypoint, *args, in: File::NULL, out: log, err: log, pgroup: true)
        Process.detach(pid)
        File.write(@pid_path, "#{pid}\n")
        pid
      end
    end

    def stop(timeout: 5.0)
      pid = running_pid
      return false unless pid

      signal(pid, 'TERM')
      unless wait_until_stopped(pid, timeout)
        signal(pid, 'KILL')
        wait_until_stopped(pid, 1.0)
      end
      FileUtils.rm_f(@pid_path)
      true
    end

    private

    def prepare_directories
      FileUtils.mkdir_p(File.dirname(@pid_path))
      FileUtils.mkdir_p(File.dirname(@log_path))
    end

    def cleanup_stale_pid
      FileUtils.rm_f(@pid_path)
      nil
    end

    def signal(pid, name)
      Process.kill(name, pid)
    rescue Errno::ESRCH
      nil
    end

    def wait_until_stopped(pid, timeout)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
      loop do
        Process.kill(0, pid)
        return false if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline

        sleep 0.05
      end
    rescue Errno::ESRCH
      true
    end
  end
end
