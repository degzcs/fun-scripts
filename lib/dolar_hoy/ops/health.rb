require 'open3'

module DolarHoy
  module Ops
    class ProcessInspector
      def stats(pid)
        output, status = Open3.capture2(
          'ps', '-o', 'rss=,%cpu=,etime=,command=', '-p', pid.to_s
        )
        return nil unless status.success?

        line = output.lines.first&.strip
        return nil if line.nil? || line.empty?

        rss_kb, cpu, elapsed, command = line.split(/\s+/, 4)
        return nil unless rss_kb && cpu && elapsed

        {
          rss_mb: rss_kb.to_f / 1024.0,
          cpu_percent: cpu.to_f,
          elapsed: elapsed,
          command: command
        }
      end
    end

    class Health
      MEMORY_WARNING_MB = 150.0
      CPU_WARNING_PERCENT = 50.0

      def initialize(control:, inspector: ProcessInspector.new, out: $stdout)
        @control = control
        @inspector = inspector
        @out = out
      end

      def report
        pid = @control.running_pid
        return report_not_running unless pid

        stats = @inspector.stats(pid)
        return report_missing_process(pid) unless stats

        out.puts '✅ Async worker: running'
        out.puts "PID: #{pid}"
        out.puts "Uptime: #{stats[:elapsed]}"
        out.puts format('Memory (RSS): %.1f MB', stats[:rss_mb])
        out.puts format('CPU: %.1f%%', stats[:cpu_percent])
        out.puts "Command: #{stats[:command]}" if stats[:command] && !stats[:command].empty?
        print_warnings(collect_warnings(stats))
      end

      private

      attr_reader :out

      def report_not_running
        out.puts 'ℹ️ Async worker: not running'
        out.puts '⚠️ Start it with: dolarhoy --async-start'
      end

      def report_missing_process(pid)
        out.puts "⚠️ Async worker: pid #{pid} not found (stale pid file)"
      end

      def collect_warnings(stats)
        warnings = []
        if stats[:rss_mb] > MEMORY_WARNING_MB
          warnings << format(
            'High memory usage: %.1f MB (warning threshold %.0f MB)',
            stats[:rss_mb], MEMORY_WARNING_MB
          )
        end
        if stats[:cpu_percent] > CPU_WARNING_PERCENT
          warnings << format(
            'High CPU usage: %.1f%% (warning threshold %.0f%%)',
            stats[:cpu_percent], CPU_WARNING_PERCENT
          )
        end
        warnings
      end

      def print_warnings(warnings)
        if warnings.empty?
          out.puts '✅ No resource warnings'
        else
          warnings.each { |warning| out.puts "⚠️ #{warning}" }
        end
      end
    end
  end
end
