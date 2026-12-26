# frozen_string_literal: true

require "test_helper"
require "waf_test_helper"

class WafDocumentTest < ActiveSupport::TestCase
  include WafTestHelper

  fixtures :orgs, :servers

  NOW = Time.utc(2026, 12, 26, 12)

  setup { @org = orgs(:acme) }

  def rules_of(server, now: NOW) = WafDocument.new(Server.find(server.id), now: now).to_h["rules"]

  def names_of(...) = rules_of(...).pluck("name")

  test "a rule goes in the shape the server reads" do
    waf_rule(@org, name: "Admin", hosts: ["a.test"], expires_at: "2026-12-27T12:00:00Z")

    rule = rules_of(servers(:alpha)).first

    assert_equal(
      {
        "name" => "Admin", "hosts" => ["a.test"], "action" => "block", "expires_at" => "2026-12-27T12:00:00Z",
        "when" => [{"field" => "path", "op" => "starts_with", "values" => ["/admin"]}]
      },
      rule.except("id")
    )
    assert_match(/\A[A-Za-z0-9_-]{1,64}\z/, rule["id"])
  end

  test "each server gets its own rules, and never those of another org" do
    waf_rule(@org, name: "everywhere")
    waf_rule(@org, name: "beta only", servers: [servers(:beta).id])
    waf_rule(orgs(:globex), name: "foreign")

    assert_equal ["everywhere"], names_of(servers(:alpha))
    assert_equal ["everywhere", "beta only"], names_of(servers(:beta))
  end

  test "off, expired and a limit on trial stay here" do
    limit = {"requests" => 10, "window_seconds" => 60}
    waf_rule(@org, name: "off", enabled: false)
    waf_rule(@org, name: "expired", expires_at: NOW.iso8601)
    waf_rule(@org, name: "trying a limit", action: "slow_down", limit: limit, trial: true)
    waf_rule(@org, name: "limit", action: "slow_down", limit: limit)
    waf_rule(@org, name: "trying", trial: true)

    assert_equal [["limit", "slow_down", limit], ["trying", "record", nil]],
      rules_of(servers(:alpha)).map { |rule| rule.values_at("name", "action", "limit") }
  end

  test "your own rules are heard before the ready-made ones" do
    WafProtection.turn_on!(@org, "attack_tools")
    waf_rule(@org, name: "My office", action: "allow")

    assert_equal ["My office", "Attack tools"], names_of(servers(:alpha))
  end

  test "the console never goes through the rules" do
    @org.update!(waf: {"mode" => "block", "hosts" => ["panel.example.com"]})

    assert_equal ["panel.example.com"], WafDocument.new(Server.find(servers(:alpha).id)).protected_hosts
  end
end
