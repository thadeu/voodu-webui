# frozen_string_literal: true

require "test_helper"
require "traffic_test_helper"
require "waf_test_helper"

class WafTestTest < ActiveSupport::TestCase
  include TrafficTestHelper
  include WafTestHelper

  fixtures :orgs, :servers

  NOW = Time.utc(2026, 12, 26, 12, 30)
  MINE = "192.0.2.10"

  setup do
    clear_traffic
    @alpha = servers(:alpha)
    @beta = servers(:beta)
  end

  teardown { clear_traffic }

  def record(server, *requests)
    lines = requests.each_with_index.map { |fields, index| traffic_line("#{server.id}-#{index}-#{fields.hash}", at: fields.delete(:at) || NOW - 60, **fields) }

    record_traffic(server, *lines, now: NOW)
  end

  def try(*conditions, action: "block", my_ip: MINE, **payload)
    rule = WafRule.new(org: @alpha.org, payload: {
      "name" => "R", "action" => action,
      "when" => conditions.map { |field, op, *values| {"field" => field, "op" => op, "values" => values} }
    }.merge(payload.stringify_keys))

    WafTest.new(rule, [@alpha, @beta], my_ip: my_ip, now: NOW)
  end

  test "every condition has to be true, and the total is of everything" do
    record(@alpha, {path: "/admin", country: "NL"}, {path: "/admin", country: "BR"}, {path: "/ADMIN/x", country: "US"}, {path: "/", country: "NL"})

    test = try(["path", "starts_with", "/admin"], ["country", "is_not", "BR"])

    assert_equal [2, 4], [test.matched, test.total]
    assert_equal({"NL" => 1, "US" => 1}, test.countries.sort.to_h)
    assert_equal ["/ADMIN/x", "/admin"], test.paths.keys.sort
  end

  test "yesterday is out, and so is a host or a server the rule is not for" do
    record(@alpha, {path: "/x", at: NOW - 25.hours}, {path: "/x"}, {path: "/x", host: "other.test"})
    record(@beta, {path: "/x"})
    path = ["path", "is", "/x"]

    assert_equal 3, try(path).matched
    assert_equal 1, try(path, hosts: ["other.test"]).matched
    assert_equal 1, try(path, servers: [@beta.id]).matched
    assert_equal 0, try(path, servers: [0]).matched
  end

  test "an address that was deleted is not somebody else" do
    record(@alpha, {ip: nil}, {ip: "10.0.0.1"})

    assert_equal 1, try(["ip", "is_not", "192.0.2.0/24"]).matched
  end

  test "it warns about your own address, seen or only written" do
    record(@alpha, {path: "/admin", ip: MINE}, *Array.new(9) { {path: "/"} })

    assert_match MINE, try(["path", "is", "/admin"]).warnings.join
    assert_match "your own address", try(["ip", "is", "192.0.2.0/24"], my_ip: "192.0.2.99", expires_at: NOW.iso8601).warnings.join
    assert_empty try(["path", "is", "/admin"], my_ip: "10.9.9.9").warnings
    assert_empty try(["path", "is", "/admin"], action: "allow").warnings, "an allow hurts nobody"
  end

  test "it warns about a rule that takes too much" do
    record(@alpha, *Array.new(8) { {path: "/"} }, *Array.new(2) { {path: "/a"} }, {path: "/b"})

    assert_empty try(["path", "is", "/a"]).warnings
    assert_match "73% of all requests", try(["path", "is", "/"]).warnings.join
  end

  test "it warns about an address with no end and about the United States" do
    assert_match "never ends", try(["ip", "is", "10.0.0.1"]).warnings.join
    assert_empty try(["ip", "is", "10.0.0.1"], expires_at: (NOW + 1.day).iso8601).warnings

    assert_match "United States", try(["country", "is", "US", "CN"]).warnings.join
    assert_match "United States", try(["country", "is_not", "BR"]).warnings.join
    assert_empty try(["country", "is", "CN"]).warnings
  end

  test "a limit counts only what passes it, per address and window" do
    limit = {"requests" => 2, "window_seconds" => 60}
    minute = NOW - NOW.to_i % 60 - 120
    record(@alpha, *Array.new(5) { |i| {ip: "10.0.0.1", at: minute + i} }, *Array.new(2) { |i| {ip: "10.0.0.2", at: minute + i} },
      {ip: "10.0.0.2", at: minute + 60})

    test = try(action: "slow_down", limit: limit)
    assert_equal [3, 1], [test.matched, test.limited_visitors]

    assert_equal 5, try(action: "slow_down", limit: limit.merge("requests" => 1)).matched
    assert_equal 4, try(action: "slow_down", limit: limit.merge("window_seconds" => 3600)).matched
  end

  test "one IPv6 network is one visitor, as on the server" do
    minute = NOW - NOW.to_i % 60 - 120
    record(@alpha, *Array.new(3) { |i| {ip: "2001:db8:1:2::#{i + 1}", at: minute + i} }, {ip: "2001:db8:1:3::1", at: minute})

    assert_equal 1, try(action: "slow_down", limit: {"requests" => 2, "window_seconds" => 60}).matched
  end

  test "what no server records cannot be tested" do
    assert_not try(["proxy", "is_not", "cloudflare"]).possible?
    assert_predicate try(["path", "is", "/"]), :possible?
  end
end
