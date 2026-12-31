require 'io/console'

module DolarHoy
  module TUI
    class Screen
      def initialize(input: $stdin, out: $stdout)
        @input = input
        @out = out
      end

      def with_screen
        @out.write("\e[?1049h\e[?25l")
        @out.flush
        @input.raw do
          yield
        end
      ensure
        @out.write("\e[?25h\e[?1049l")
        @out.flush
      end

      def size
        rows, cols = @out.winsize
        rows = 30 if rows.to_i < 5
        cols = 100 if cols.to_i < 20
        [cols, rows]
      rescue StandardError
        [100, 30]
      end

      def draw(frame)
        @out.write("\e[H#{frame.gsub("\n", "\r\n")}\e[J")
        @out.flush
      end

      def bell
        @out.write("\a")
        @out.flush
      end

      def read_key(timeout)
        ready = IO.select([@input], nil, nil, timeout)
        return nil unless ready

        first = @input.read_nonblock(1)
        return first unless first == "\e"

        return first unless IO.select([@input], nil, nil, 0.02)

        sequence = @input.read_nonblock(2)
        {
          'A' => :up, 'B' => :down, 'C' => :right, 'D' => :left
        }[sequence[-1]] || first
      rescue IO::WaitReadable, EOFError
        nil
      end
    end
  end
end
