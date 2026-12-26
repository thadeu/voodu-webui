# frozen_string_literal: true

require "test_helper"
require "traffic_test_helper"
require "waf_test_helper"

# From a request in the warehouse to the message somebody gets.
class TrafficAlertTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include TrafficTestHelper
  include WafTestHelper

  fixtures :orgs, :servers

  NOW = Time.utc(2026, 12, 26, 12, 30)

  setup do
    travel_to NOW
    clear_traffic
    @server = servers(:alpha)
    @sent = 0
    heard
  end

  teardown do
    travel_back
    clear_traffic
  end

  def heard = TrafficSetting.for_update(@server).answered!({"settings" => {"enabled" => true}})

  def hits(count, at: Time.current - 60, **fields)
    record_traffic(@server, *Array.new(count) { traffic_line("r#{@sent += 1}", at: at, **fields) })
  end

  def rule(kind, threshold:, minutes: 5, site: nil, **fields)
    @server.alert_rules.create!(name: "R#{kind} #{site}", metric_kind: kind, target_kind: site ? "site" : "host", target_name: site,
      comparator: "gte", threshold: threshold, duration_minutes: minutes, **fields)
  end

  def firing?(rule)
    AlertEvaluator.run(@server)
    rule.reload.firing?
  end

  # ── 5xx ──

  test "a site that fails is told within the window, and again when it is well" do
    alert = rule("traffic_5xx_rate", threshold: 5)
    hits(500, host: "busy.test")
    hits(18, host: "shop.test")
    hits(2, host: "shop.test", status: 502, path: "/checkout")

    assert firing?(alert), "10% of a small site, 0.4% of the server"
    event = alert.open_event
    assert_equal ["alpha · shop.test", 10.0, "/checkout, 20 requests"], [event.target_label, event.last_value, event.details_text]

    travel 9.minutes
    heard
    hits(30, host: "shop.test")
    assert_not firing?(alert)
    assert_equal "resolved", event.reload.state
  end

  test "few requests, other answers and old failures are not an alert" do
    alert = rule("traffic_5xx_rate", threshold: 5)
    hits(19, status: 500)
    hits(40, host: "b.test", status: 404)
    hits(40, host: "c.test", status: 500, at: NOW - 6.minutes)

    assert_not firing?(alert)
    assert_equal "ok", alert.last_status

    alert.update!(duration_minutes: 10)
    assert firing?(alert), "a longer window reaches them"
  end

  test "a rule about one site does not see the others" do
    hits(30, host: "a.test", status: 500)

    assert_not firing?(rule("traffic_5xx_rate", threshold: 5, site: "b.test"))
    assert firing?(rule("traffic_5xx_rate", threshold: 5, site: "a.test"))
  end

  test "silence is no news: it neither fires nor resolves" do
    alert = rule("traffic_5xx_rate", threshold: 5)
    hits(30, status: 500)
    assert firing?(alert)

    travel 20.minutes
    assert firing?(alert), "the server stopped answering, not failing"
    assert_equal "stale", alert.last_status

    heard
    assert_not firing?(alert)
  end

  # ── Above normal ──

  # 120 requests at 12h on three days: 20 in a window of ten minutes.
  def history(days: 1..3) = days.each { |day| hits(120, at: NOW - day.days) }

  test "five times the same hour of other days" do
    history
    alert = rule("traffic_spike", threshold: 5, minutes: 10)

    hits(99)
    assert_not firing?(alert)

    hits(1)
    assert firing?(alert)
    assert_equal "5 × normal", alert.format_value(alert.last_value)
  end

  test "normal is about the hour, and needs days of history" do
    hits(500)
    alert = rule("traffic_spike", threshold: 5, minutes: 10)
    (1..3).each { |day| hits(5, at: NOW - day.days - 5.hours) }
    assert_not firing?(alert), "no history at this hour"

    history(days: 1..2)
    assert_not firing?(alert), "two days are not a habit"

    history(days: 3..3)
    assert firing?(alert)
  end

  # ── WAF ──

  test "the WAF alert counts what was refused and names the rule and the country" do
    blocker = waf_rule(@server.org, name: "Scanner 198.51.100.7")
    hits(3, waf: "block", waf_rule: blocker.id, country: "NL", ip: "198.51.100.7")
    hits(9, waf_seen: ",#{blocker.id}")
    hits(9, waf: "slow_down", waf_rule: blocker.id)
    alert = rule("waf_blocked", threshold: 4, minutes: 10)
    assert_not firing?(alert)

    hits(1, waf: "block", waf_rule: "gone", country: "NL")
    assert firing?(alert)
    assert_equal "Scanner an address, Netherlands, 4 requests", alert.open_event.details_text
  end

  # ── What leaves ──

  test "no message carries an address" do
    destination = AlertDestination.new(name: "Hook")
    hits(30, status: 500, path: "/from/203.0.113.7/2001:db8::1", ip: "203.0.113.7")
    alert = rule("traffic_5xx_rate", threshold: 5)
    assert firing?(alert)

    payload = AlertPayload.for(alert.open_event, "firing", destination)
    assert_equal "/from/an address/an address", payload[:details]["path"]
    assert_equal "alpha · shop.example.com", payload[:target]
    assert_no_match(/203\.0\.113|2001:db8/, payload.to_json)
  end

  test "a site has only traffic metrics, and a pod has none of them" do
    build = ->(kind, target, name) { @server.alert_rules.build(name: "x", metric_kind: kind, target_kind: target, target_name: name, target_scope: "s", threshold: 5, comparator: "gte", duration_minutes: 5).valid? }

    assert build.call("traffic_5xx_rate", "site", "a.test")
    assert build.call("traffic_5xx_rate", "host", nil)
    assert_not build.call("traffic_5xx_rate", "site", nil)
    assert_not build.call("traffic_5xx_rate", "pod", "web")
    assert_not build.call("cpu", "site", "a.test")
  end

  # ── The switches of Configurations ──

  test "a switch makes a rule that tells every destination, and keeps what was tuned" do
    hook = @server.org.alert_destinations.create!(name: "Hook", kind: "webhook", endpoint: "https://hooks.example.com/x")
    TrafficAlertSwitches.set(@server, "alert_5xx", true)
    made = @server.alert_rules.find_by!(metric_kind: "traffic_5xx_rate")
    assert_equal [5.0, 300, [hook.id]], [made.threshold, made.duration_seconds, made.alert_destination_ids]

    made.update!(threshold: 20)
    TrafficAlertSwitches.set(@server, "alert_5xx", false)
    assert_not TrafficAlertSwitches.on?(@server, "alert_5xx")

    TrafficAlertSwitches.set(@server, "alert_5xx", true)
    assert_equal [20.0, 1], [made.reload.threshold, @server.alert_rules.where(metric_kind: "traffic_5xx_rate").count]
  end

  test "every switch makes a valid rule, also when its name is taken" do
    @server.alert_rules.create!(name: "5xx above 5%", metric_kind: "cpu", threshold: 5, duration_minutes: 5)

    TrafficAlertSwitches::ALL.each_key { |name| TrafficAlertSwitches.set(@server, name, true) }

    assert(TrafficAlertSwitches::ALL.keys.all? { |name| TrafficAlertSwitches.on?(@server, name) })
  end
end
