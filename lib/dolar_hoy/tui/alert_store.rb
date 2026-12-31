require 'fileutils'
require 'json'

module DolarHoy
  module TUI
    class AlertStore
      attr_reader :path

      def initialize(path: nil)
        @path = path
      end

      def load
        return { threshold: nil, armed: true } if @path.nil? || !File.exist?(@path)

        data = JSON.parse(File.read(@path))
        threshold = data['threshold']
        threshold = nil unless threshold.is_a?(Numeric) && threshold.finite? && threshold.positive?
        armed = threshold && data.fetch('armed', true) != false
        { threshold: threshold&.to_f, armed: threshold ? armed : true }
      rescue StandardError
        { threshold: nil, armed: true }
      end

      def save(threshold:, armed:)
        return true if @path.nil?

        FileUtils.mkdir_p(File.dirname(@path))
        File.write(@path, JSON.generate(threshold: threshold, armed: armed))
        true
      rescue StandardError
        false
      end
    end
  end
end
