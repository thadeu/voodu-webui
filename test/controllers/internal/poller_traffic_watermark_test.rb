# frozen_string_literal: true

require "test_helper"
require "traffic_test_helper"

module Internal
  # GET /internal/poller/traffic_watermark: where the poller continues from. Too
  # late loses requests, too early only sends some of them twice.
  class PollerTrafficWatermarkTest < ActionDispatch::IntegrationTest
    include TrafficTestHelper

    fixtures :orgs, :servers

    TOKEN = "test-internal-token-aaaaaaaaaaaaaaaa"

    setup do
      ENV["POLLER_TOKEN"] = TOKEN
      clear_traffic
    end

    teardown do
      ENV.delete("POLLER_TOKEN")
      clear_traffic
    end

    def watermark(headers: {"X-Voodu-Internal-Token" => TOKEN}, **params)
      get internal_poller_traffic_watermark_path(**params), headers: headers

      response.parsed_body
    end

    test "the newest request of that server, and of no other" do
      at = Time.current.change(usec: 0) - 1.hour
      record_traffic(servers(:alpha), traffic_line("a", at: at - 60), traffic_line("b", at: at))
      record_traffic(servers(:beta), traffic_line("c", at: at + 60))

      assert_equal({"version" => 1, "since" => at.to_i}, watermark(server_id: servers(:alpha).id))
    end

    test "a server with no traffic starts from the beginning" do
      assert_equal 0, watermark(server_id: servers(:alpha).id)["since"]
    end

    test "it needs a server that exists" do
      watermark
      assert_response :bad_request

      watermark(server_id: 999_999)
      assert_response :not_found
    end

    test "it needs the internal token" do
      watermark(server_id: servers(:alpha).id, headers: {})

      assert_response :unauthorized
    end
  end
end
