module DolarHoy
  module TUI
    class Notifier
      def notify(title:, body:)
        return unless RUBY_PLATFORM.include?('darwin')

        script = "display notification \"#{escape(body)}\" with title \"#{escape(title)}\""
        pid = Process.spawn('osascript', '-e', script, out: File::NULL, err: File::NULL)
        Process.detach(pid)
        true
      rescue StandardError
        false
      end

      private

      def escape(text)
        text.to_s.gsub(/["\\]/) { |char| "\\#{char}" }
      end
    end
  end
end
