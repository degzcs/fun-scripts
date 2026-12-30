module DolarHoy
  module TUI
    module Chart
      BRAILLE_BITS = [
        [0x01, 0x08],
        [0x02, 0x10],
        [0x04, 0x20],
        [0x40, 0x80]
      ].freeze
      BLOCKS = %w[▁ ▂ ▃ ▄ ▅ ▆ ▇ █].freeze

      module_function

      def braille(values, width:, height:)
        return Array.new(height) { ' ' * width } if values.empty? || width <= 0 || height <= 0

        pixel_width = width * 2
        pixel_height = height * 4
        min, max = values.minmax
        grid = Array.new(height) { Array.new(width, 0) }

        points = values.each_with_index.map do |value, index|
          x = values.size == 1 ? pixel_width - 1 : (index * (pixel_width - 1) / (values.size - 1).to_f).round
          y = max == min ? pixel_height / 2 : ((value - min) / (max - min).to_f * (pixel_height - 1)).round
          [x, pixel_height - 1 - y]
        end

        points.each_cons(2) { |from, to| draw_line(grid, from, to, width, height) }
        points.each { |point| set_pixel(grid, point[0], point[1], width, height) }

        grid.map do |row|
          row.map { |bits| (0x2800 + bits).chr(Encoding::UTF_8) }.join
        end
      end

      def sparkline(values, width: nil)
        return '' if values.empty?

        values = values.last(width) if width
        min, max = values.minmax
        values.map do |value|
          level = max == min ? 3 : ((value - min) / (max - min).to_f * (BLOCKS.size - 1)).round
          BLOCKS[level]
        end.join
      end

      def draw_line(grid, from, to, width, height)
        x0, y0 = from
        x1, y1 = to
        dx = (x1 - x0).abs
        dy = -(y1 - y0).abs
        sx = x0 < x1 ? 1 : -1
        sy = y0 < y1 ? 1 : -1
        err = dx + dy
        x = x0
        y = y0

        loop do
          set_pixel(grid, x, y, width, height)
          break if x == x1 && y == y1

          e2 = 2 * err
          if e2 >= dy
            err += dy
            x += sx
          end
          if e2 <= dx
            err += dx
            y += sy
          end
        end
      end

      def set_pixel(grid, x, y, width, height)
        return if x.negative? || y.negative?

        col = x / 2
        row = y / 4
        return if col >= width || row >= height

        grid[row][col] |= BRAILLE_BITS[y % 4][x % 2]
      end
    end
  end
end
