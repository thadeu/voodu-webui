# frozen_string_literal: true

require "test_helper"
require "waf_test_helper"

class WafRuleFormTest < ActiveSupport::TestCase
  include WafTestHelper

  fixtures :orgs, :servers

  NOW = Time.utc(2026, 12, 26, 12)

  setup do
    @org = orgs(:acme)
    @servers = [servers(:alpha), servers(:beta)]
  end

  def form(rule = WafRule.new(org: @org)) = WafRuleForm.new(rule, @servers)

  def fields(**changes)
    ActionController::Parameters.new({
      name: " Admin ", action_name: "block", ends: "never",
      when: {"0" => {field: "path", op: "starts_with", text: "/admin"}, "7" => {field: "country", op: "is_not", text: "Brazil, pt"}}
    }.merge(changes)).permit!
  end

  def payload_of(**changes) = form.assign(fields(**changes), now: NOW).rule.payload

  test "the fields become the rule" do
    assert_equal(
      {
        "name" => "Admin", "action" => "block",
        "when" => [
          {"field" => "path", "op" => "starts_with", "values" => ["/admin"]},
          {"field" => "country", "op" => "is_not", "values" => %w[BR PT]}
        ]
      },
      payload_of
    )
  end

  test "where, until when and how much" do
    assert_equal ["a.test", "*.b.test"], payload_of(hosts: ["a.test", "*.b.test", "", "a.test"])["hosts"]
    assert_equal [servers(:beta).id], payload_of(servers: [servers(:beta).id.to_s, "of somebody else"])["servers"]
    assert_equal [nil, nil], payload_of.values_at("hosts", "servers")
    assert_equal ["2026-12-26T13:00:00Z", "2026-12-27T12:00:00Z", "2027-01-02T12:00:00Z", nil],
      %w[1h 24h 7d never].map { |ends| payload_of(ends: ends)["expires_at"] }
    assert_equal({"requests" => 60, "window_seconds" => 600},
      payload_of(action_name: "slow_down", limit_requests: "60", limit_window: "600")["limit"])
    assert_nil payload_of(limit_requests: "60", limit_window: "600")["limit"], "only a limit has a limit"
  end

  test "the conditions keep the order of the rows, not of their numbers" do
    rows = {"7" => {field: "host", op: "is", text: "a.test"}, "0" => {field: "path", op: "is", text: "/a"}}

    assert_equal %w[host path], payload_of(when: rows)["when"].pluck("field")
  end

  test "an empty row is not a condition, and nonsense is not an error page" do
    assert_equal %w[BR PT], payload_of(when: {"0" => {field: "country", op: "is", picks: %w[BR PT]}})["when"][0]["values"]
    assert_equal 1, payload_of(when: {"0" => {field: "path", op: "is", text: "/a"}, "1" => {field: "ip", op: "is", text: " "}})["when"].size
    assert_nil payload_of(when: "x")["when"]
    assert_nil payload_of(when: {"0" => "x"})["when"]
  end

  test "recording first is for what can hurt" do
    trial = ->(action, trial) { form.assign(fields(action_name: action), now: NOW).tap { |f| f.save(trial: trial, now: NOW) }.rule.trial? }

    assert trial.call("block", true)
    assert_not trial.call("block", false)
    assert_not trial.call("allow", true)
  end

  test "editing a rule keeps its trial, its end and its protection" do
    rule = waf_rule(@org, trial_since: "2026-12-26T01:00:00Z", expires_at: "2026-12-30T00:00:00Z")
    edit = form(rule)
    assert_equal "keep", edit.ends

    edit.assign(fields(ends: "keep"), now: NOW).save(trial: true, now: NOW)

    assert_equal ["2026-12-26T01:00:00Z", "2026-12-30T00:00:00Z"], rule.reload.payload.values_at("trial_since", "expires_at")
  end

  test "a form shows what was saved" do
    rule = waf_rule(@org, servers: [servers(:beta).id], when: [{"field" => "country", "op" => "is", "values" => %w[BR US]}])

    assert_equal "Brazil, United States", form(rule).text_of(rule.conditions.first)
  end

  test "a rule of a server that was removed does not become one for all" do
    rule = waf_rule(@org, servers: ["gone"])

    assert_includes form(rule).server_choices, {value: "gone", label: "A server that was removed"}
    assert_equal ["gone"], form(rule).assign(fields(servers: ["gone"])).rule.server_ids
  end

  test "a text comparison of a country ignores what was picked before" do
    rows = {"0" => {field: "country", op: "contains", text: "united", picks: %w[BR]}}

    assert_equal ["united"], payload_of(when: rows)["when"][0]["values"]
  end

  test "the filters of Analytics become a rule" do
    built = WafRuleForm.from_filters(@org, @servers, {host: "a.test", path: "/users/:id/x", ip: "10.0.0.1", country: "NL", browser: "Go"})

    assert_equal [%w[path starts_with /users/], %w[ip is 10.0.0.1], %w[country is NL], %w[browser contains go-http-client]],
      built.rule.conditions.map { |condition| [condition.field, condition.op, *condition.values] }
    assert_equal [["a.test"], "7d"], [built.rule.hosts, built.ends]
  end

  # "Contains Safari" is also every Chrome.
  test "a browser of people never becomes a condition" do
    assert_equal [nil, nil, nil, "curl", "sqlmap", nil], ["Chrome", "Safari", "Edge", "curl", "sqlmap", nil].map { |name| WafRuleForm.agent_word(name) }
  end
end
