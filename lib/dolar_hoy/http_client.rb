require 'net/http'
require 'uri'

module DolarHoy
  class HttpClient
    USER_AGENT = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) ' \
                 'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36'

    def get(url, accept: 'text/html,application/xhtml+xml', user_agent: USER_AGENT)
      uri = URI(url)
      request = Net::HTTP::Get.new(uri)
      request['User-Agent'] = user_agent
      request['Accept'] = accept
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |http| http.request(request) }
      raise HttpError, "Request failed with HTTP #{response.code}" unless response.is_a?(Net::HTTPSuccess)

      response.body
    end
  end
end
