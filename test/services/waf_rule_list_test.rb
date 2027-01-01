# frozen_string_literal: true

require "test_helper"
require "traffic_test_helper"
require "waf_test_helper"

class WafRuleListTest < ActiveSupport::TestCase
  include TrafficTestHelper
  include WafTestHelper

  fixtures :all

  setup do
    clear_traffic
    @org = orgs(:acme)

    waf_rule(@org, name: "Crawlers", when: [{"field" => "browser", "op" => "contains", "values" => %w[crawler]}])
    waf_rule(@org, name: "Outside Brazil", action: "record", when: [{"field" => "country", "op" => "is_not", "values" => %w[BR]}])
    waf_rule(@org, name: "Admin", hosts: %w[shop.test], trial: true)
    waf_rule(@org, name: "Office", action: "allow", enabled: false, when: [{"field" => "ip", "op" => "is", "values" => %w[203.0.113.7]}])
  end

  teardown { clear_traffic }

  def list(search = "", show_ips: true, **params)
    data = WafPageData.new(Org.find(@org.id), @org.servers.to_a, manage: true, show_ips: show_ips)

    WafRuleList.new(data, {log_query: search, **params})
  end

  def names(...) = list(...).rules.map(&:name)

  test "it opens in the order in which the rules are heard" do
    assert_equal ["Crawlers", "Outside Brazil", "Admin", "Office"], names
    assert_predicate list, :in_order?
    assert_not_predicate list("state:on"), :in_order?
    assert_equal 3, list("name:Admin").then { |found| found.place_of(found.rules.first) }
  end

  test "each field finds what the row says" do
    {
      "name:admin" => ["Admin"], "name:out*" => ["Outside Brazil"], "-name:*a*" => ["Office"],
      "action:block" => ["Crawlers"], "action:(block OR allow)" => ["Crawlers", "Office"],
      "state:off" => ["Office"], "state:trial" => ["Admin"], 'state:"On trial"' => ["Admin"],
      "host:shop.test" => ["Admin"], "-host:*shop*" => ["Crawlers", "Outside Brazil", "Office"],
      "when:brazil" => ["Outside Brazil"], "-when:*browser*" => ["Outside Brazil", "Admin", "Office"],
      "brazil" => ["Outside Brazil"], "state:on -action:record" => ["Crawlers"], "matches:0 state:off" => ["Office"],
      "matches:>=1" => []
    }.each { |search, found| assert_equal found, names(search), search }
  end

  test "what cannot be read finds nothing and says why" do
    ["colour:red", "action:explode", "matches:many", "state:>3", 'name:"open', "name:a OR name:b"].each do |search|
      assert_predicate list(search).error, :present?, search
      assert_empty names(search), search
    end
  end

  test "an address cannot be found by who may not read it" do
    assert_equal ["Office"], names("when:203.0")
    assert_empty names("when:203.0", show_ips: false)
    assert_empty names("203.0", show_ips: false)
  end

  test "every column sorts both ways" do
    WafRuleList::SORTS.each_key { |column| assert_equal names(sort: column).sort, names(sort: "-#{column}").sort }

    assert_equal %w[Admin Crawlers Office], names(sort: "name").first(3)
    assert_equal "Office", names(sort: "-on").first
    assert_equal "order", list(sort: "payload").sort
  end

  test "the menu offers what the rest of the filter still finds" do
    assert_equal [["shop.test", "shop.test", 1]], list.suggestions("host", "shop")
    assert_equal ["slow_down", "Slow down", 0], list("state:on").suggestions("action", "slow").first
    assert_empty list("state:off").suggestions("host", "shop")
  end
end
