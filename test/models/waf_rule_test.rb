# frozen_string_literal: true

require "test_helper"
require "waf_test_helper"

class WafRuleTest < ActiveSupport::TestCase
  include WafTestHelper

  fixtures :orgs, :servers

  setup { @org = orgs(:acme) }

  def errors_of(**payload)
    rule = WafRule.new(org: @org, payload: {
      name: "R", action: "block", when: [{"field" => "path", "op" => "is", "values" => ["/x"]}]
    }.merge(payload))
    rule.valid?
    rule.errors.attribute_names
  end

  test "what each action needs" do
    assert_empty errors_of
    assert_equal [:name], errors_of(name: "")
    assert_equal [:name], errors_of(name: "x" * 81)
    assert_equal [:action], errors_of(action: "explode")
    assert_equal [:when], errors_of(when: [])
    assert_equal [:when], errors_of(when: [{"field" => "path", "op" => "is", "values" => ["x"]}])
    assert_equal [:when], errors_of(when: Array.new(11) { {"field" => "path", "op" => "is", "values" => ["/x"]} })
  end

  test "a limit may have no condition, and must have a number and a window" do
    limit = {"requests" => 60, "window_seconds" => 60}

    assert_empty errors_of(action: "slow_down", when: [], limit: limit)
    assert_equal [:limit], errors_of(action: "slow_down").uniq
    assert_equal [:limit], errors_of(action: "slow_down", limit: limit.merge("requests" => 0))
    assert_equal [:limit], errors_of(action: "slow_down", limit: limit.merge("window_seconds" => 7))
  end

  test "hosts are names or wildcards, and Cloudflare is proved one by one" do
    assert_empty errors_of(hosts: ["a.test", "*.b.test"])
    assert_equal [:hosts], errors_of(hosts: ["api.*.test"])
    assert_equal [:hosts], errors_of(protection: "only_cloudflare", hosts: ["*.b.test"])
    assert_equal [1, 2], [waf_rule(@org, hosts: ["a.test"]), waf_rule(@org, hosts: ["*.a.test"])].map(&:schema)
  end

  test "on trial it records, and doing it for real is one step" do
    rule = waf_rule(@org, trial: true)
    assert_equal ["record", "block"], [rule.effective_action, rule.action]

    rule.enforce!

    assert_equal "block", WafRule.find(rule.id).effective_action
  end

  test "a new rule goes last" do
    names = %w[a b c].map { |name| waf_rule(@org, name: name).name }

    assert_equal names, @org.waf_rules.reload.map(&:name)
  end

  test "a protection starts by recording, and turning it on again keeps what it was" do
    rule = WafProtection.turn_on!(@org, "scanner_paths")
    assert rule.trial?

    rule.enforce!
    rule.update!(enabled: false)
    @org.reload
    again = WafProtection.turn_on!(@org, "scanner_paths")

    assert_equal [rule.id, true, false], [again.id, again.enabled?, again.trial?]
  end

  test "the lists of paths and tools spare the pages people use" do
    pages = %w[/ /login /users/sign_in /api/v1/orders /assets/app.js /.well-known/acme-challenge/x /blog/environment]
    browsers = ["Chrome", "Safari", "Firefox", "Edge", "Googlebot", "curl", "Python", nil]

    %w[scanner_paths attack_tools].each do |key|
      rule = WafProtection.turn_on!(@org, key)
      assert rule.valid?, key

      rule.conditions.each do |condition|
        spared = {"path" => pages, "browser" => browsers}.fetch(condition.field)

        assert_empty spared.select { |value| condition.match?(value) }, key
      end
    end
  end
end
