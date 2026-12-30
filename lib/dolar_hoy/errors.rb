module DolarHoy
  class Error < StandardError; end
  class HttpError < Error; end
  class ParseError < Error; end
  class UnknownSourceError < Error; end
end
