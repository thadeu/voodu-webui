# frozen_string_literal: true

require "test_helper"
require "traffic_test_helper"
require "waf_test_helper"

class WafCloudflareProofTest < ActiveSupport::TestCase
  include TrafficTestHelper
  include WafTestHelper

  fixtures :orgs, :servers

  NOW = Time.utc(2026, 12, 26, 12)
  HOST = "shop.test"

  setup do
    clear_traffic
    @org = orgs(:acme)
    @org.update!(waf: {"mode" => "block"})
    @alpha = servers(:alpha)
    @rule = waf_rule(@org, name: "CF", hosts: [HOST], protection: "only_cloudflare", when: nil, trial: true)
  end

  teardown { clear_traffic }

  # Puts the rules on a server, for real as far as this side can know.
  def applied(server, at: NOW - 2.hours, **report)
    client = Object.new
    client.define_singleton_method(:put_waf) { |document, **| {"version" => document["version"]} }
    setting = TrafficSetting.for_update(Server.find(server.id))
    WafSync.new(setting, now: at).run(client)
    setting.answered!({"waf" => {"version" => 1}}.merge(report.stringify_keys), now: NOW)
  end

  def hit(id, server: @alpha, at: NOW - 60, host: HOST, **fields) = record_traffic(server, traffic_line(id, at: at, host: host, **fields), now: NOW)

  def missing = WafCloudflareProof.new(WafRule.find(@rule.id), now: NOW).missing

  test "one request through Cloudflare is the proof, also among others that went around" do
    applied(@alpha)
    hit("around", waf_seen: ",#{@rule.id}")
    assert_match "No request of shop.test came through Cloudflare on alpha", missing

    hit("through")
    assert_nil missing
  end

  # The host that would go offline: nothing is marked because nobody looked.
  test "what came before the rule ran there proves nothing" do
    hit("early", at: NOW - 3.hours)
    assert_match "alpha is not running this rule yet", missing

    applied(@alpha)
    assert_match "No request of shop.test came through", missing
  end

  test "a request that never met the rule proves nothing" do
    applied(@alpha)
    hit("allowed", waf: "allow", waf_rule: "x")
    hit("certificate", path: "/.well-known/acme-challenge/abc")
    hit("elsewhere", host: "other.test")

    assert_match "No request of shop.test came through", missing
  end

  test "every server that serves the host needs its own proof" do
    applied(@alpha)
    applied(servers(:beta))
    hit("a")
    hit("b", server: servers(:beta), waf_seen: ",x,#{@rule.id}")

    assert_match "on beta", missing
  end

  test "a silent host, a rule left out and a WAF that is off are not proof" do
    applied(@alpha)
    assert_match "had no request", missing

    hit("a")
    applied(@alpha, router: {"inactive_rules" => [{"id" => @rule.id, "reason" => "x"}]})
    assert_match "not running this rule", missing

    @org.update!(waf: {"mode" => "off"})
    assert_match "The WAF is off", missing
  end

  test "time with the rules turned off does not count" do
    applied(@alpha, waf: {"version" => 1, "turned_off" => true})
    hit("while off", at: NOW - 30.minutes)
    setting = TrafficSetting.of(@alpha)
    WafSync.new(setting, now: NOW - 10.minutes).run(nil)
    setting.answered!({"waf" => {"version" => 1}}, now: NOW)

    assert_match "No request of shop.test came through", missing

    hit("after")
    assert_nil missing
  end
end
