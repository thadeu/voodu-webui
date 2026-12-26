# frozen_string_literal: true

require "test_helper"
require "traffic_test_helper"

class WafProtectionTest < ActiveSupport::TestCase
  include TrafficTestHelper

  fixtures :orgs, :servers

  setup do
    clear_traffic
    @org = orgs(:acme)
  end

  teardown { clear_traffic }

  def on!(key) = WafProtection.turn_on!(Org.find(@org.id), key)

  test "every protection is a rule the server accepts, and starts by recording" do
    WafProtection::ALL.each_key do |key|
      rule = WafProtection.start(@org, key)
      rule.payload = rule.payload.merge("hosts" => ["shop.test"])

      assert_predicate rule, :valid?, "#{key}: #{rule.errors.full_messages}"
      assert_predicate rule, :trial?
    end
  end

  test "an old choice survives off and on, except for the one that can take a site down" do
    on!("too_many_requests").enforce!
    assert_not on!("too_many_requests").trial?

    cloudflare = WafProtection.start(@org, "only_cloudflare")
    assert_not cloudflare.save, "it needs hosts"
    cloudflare.update!(payload: cloudflare.payload.merge("hosts" => ["shop.test"]))
    cloudflare.enforce!
    assert_predicate on!("only_cloudflare"), :trial?
  end

  test "the sign-in guard guesses the paths from what was posted" do
    guess = -> { WafProtection.start(@org, "sign_in_guard", servers: [servers(:alpha)]).conditions.last.values }
    assert_equal WafProtection::SIGN_IN_PATHS, guess.call

    at = 1.hour.ago
    record_traffic(servers(:alpha), traffic_line("a", at: at, method: "POST", path: "/users/sign_in"),
      traffic_line("b", at: at, method: "POST", path: "/orders"), traffic_line("c", at: at, method: "GET", path: "/login"))

    assert_equal ["/users/sign_in"], guess.call
  end

  test "a limit of a protection can be changed, and its conditions are its own" do
    rule = on!("too_many_requests")
    rule.update!(payload: rule.payload.merge("limit" => {"requests" => 50, "window_seconds" => 600},
      "when" => [{"field" => "path", "op" => "is_not", "values" => ["/webhooks"]}]))

    assert_equal [50, "/webhooks"], [rule.reload.limit["requests"], rule.conditions.first.values.first]
  end
end
