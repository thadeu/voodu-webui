# frozen_string_literal: true

require "test_helper"
require "traffic_test_helper"
require "waf_test_helper"

class WafPageDataTest < ActiveSupport::TestCase
  include TrafficTestHelper
  include WafTestHelper

  fixtures :orgs, :servers

  NOW = Time.utc(2026, 12, 26, 12, 30)

  setup do
    clear_traffic
    @org = orgs(:acme)
    @alpha = servers(:alpha)
    @beta = servers(:beta)
  end

  teardown { clear_traffic }

  def data(servers: [@alpha, @beta], manage: true, show_ips: true)
    WafPageData.new(Org.find(@org.id), servers, manage: manage, show_ips: show_ips, now: NOW)
  end

  def hit(id, server: @alpha, at: NOW - 60, **fields) = record_traffic(server, traffic_line(id, at: at, **fields), now: NOW)

  test "each request counts once per rule, whatever came of it" do
    block = waf_rule(@org, name: "Block")
    trial = waf_rule(@org, name: "Trial", trial: true)
    other = waf_rule(@org, name: "Other", trial: true)
    hit("a", waf: "block", waf_rule: block.id, waf_seen: ",#{trial.id}")
    hit("b", waf_seen: ",#{trial.id},#{other.id}")
    hit("c", waf: "record", waf_rule: block.id)
    hit("old", waf: "block", waf_rule: block.id, at: NOW - 25.hours)
    hit("free")

    page = data

    assert_equal [2, 2, 1], [block, trial, other].map { |rule| page.matches_of(rule) }
    assert_equal [1, 0, 2, 0], page.stats.map { |_, count, _| count }
    assert_equal "25.0% of requests, last 24h", page.stats.first.last
  end

  test "a limit on trial is counted here, because no server runs it" do
    rule = waf_rule(@org, path: "/api", action: "slow_down", limit: {"requests" => 1, "window_seconds" => 60}, trial: true)
    3.times { |index| hit("a#{index}", path: "/api", at: NOW - NOW.to_i % 60 - 60) }

    assert_equal 2, data.matches_of(rule)
  end

  test "the latest matches name the rule, also after it is gone" do
    rule = waf_rule(@org, name: "Trial", trial: true)
    hit("a", waf_seen: ",#{rule.id}", path: "/one")
    hit("b", waf: "block", waf_rule: "gone", path: "/two", at: NOW - 30)

    assert_equal [["/two", "A rule that was removed", "Blocked"], ["/one", "Trial", "Recorded"]],
      data.latest.map { |match| [match.path, match.rule, match.result] }
  end

  test "who may not see addresses gets none, in the rules or in the matches" do
    waf_rule(@org, when: [{"field" => "ip", "op" => "is", "values" => ["203.0.113.7"]}])
    hit("a", waf: "block", waf_rule: "x")

    hidden = data(manage: false, show_ips: false)

    assert_no_match "203.0.113.7", [hidden.latest.map(&:to_h), hidden.rules.map { |rule| hidden.summary(rule) }].to_s
    assert_match "203.0.113.7", data.summary(data.rules.first)
  end

  test "a member reads the rules of their servers and hosts only" do
    hit("a", host: "mine.test")
    hit("b", server: @beta, host: "theirs.test")
    waf_rule(@org, name: "all")
    waf_rule(@org, name: "my host", hosts: ["mine.test"])
    waf_rule(@org, name: "their host", hosts: ["theirs.test"])
    waf_rule(@org, name: "their server", servers: [@beta.id])
    waf_rule(@org, name: "my domain", hosts: ["*.mine.test"])
    waf_rule(@org, name: "their condition", when: [{"field" => "host", "op" => "starts_with", "values" => ["theirs"]}])

    assert_equal ["all", "my host", "my domain"], data(servers: [@alpha], manage: false).rules.map(&:name)
    assert_equal 6, data(servers: [@alpha]).rules.size
  end

  test "what a rule needs somebody to know" do
    ended = waf_rule(@org, expires_at: (NOW - 1).iso8601)
    ending = waf_rule(@org, expires_at: (NOW + 1.hour).iso8601)
    ready = waf_rule(@org, trial_since: (NOW - 24.hours).iso8601)
    trying = waf_rule(@org, trial_since: (NOW - 23.hours).iso8601)
    left_out = waf_rule(@org)
    TrafficSetting.for_update(@beta).answered!({"router" => {"inactive_rules" => [{"id" => left_out.id, "reason" => "no country database"}]}})

    notes = [ended, ending, ready, trying, left_out].map { |rule| data.note_of(rule)&.last }

    assert_equal [false, false, true, nil, true], notes
    assert_equal "No country database", data.note_of(left_out).first
  end
end
