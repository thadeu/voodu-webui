# frozen_string_literal: true

require "test_helper"
require "traffic_test_helper"
require "waf_test_helper"

class TrafficLogsTest < ActiveSupport::TestCase
  include TrafficTestHelper
  include WafTestHelper

  fixtures :orgs, :servers

  NOW = Time.utc(2026, 12, 26, 12, 30)

  setup do
    clear_traffic
    @alpha = servers(:alpha)
    @beta = servers(:beta)
    travel_to NOW

    @outside = waf_rule(orgs(:acme), name: "Outside Brazil")
    @scanners = waf_rule(orgs(:acme), name: "A scanner")

    hit("home", path: "/", at: 50, ms: 5)
    hit("git", path: "/.git/config", status: 403, country: "NL", ip: "85.11.167.51", browser: nil, ms: 1, at: 40,
      waf: "block", waf_rule: @scanners.id)
    hit("api", path: "/api_v1", status: 500, country: "US", host: "api.example.com", method: "POST", ms: 2400, at: 30, waf_seen: ",#{@outside.id},#{@scanners.id}")
    hit("slow", server: @beta, path: "/login", status: 429, country: nil, ms: 20, at: 20, waf: "slow_down", waf_rule: @outside.id)
    hit("old", path: "/old", at: 90)
  end

  teardown do
    travel_back
    clear_traffic
  end

  def hit(id, at:, server: @alpha, **fields) = record_traffic(server, traffic_line(id, at: NOW - at.minutes, **fields), now: NOW)

  def logs(show_ips: true, **params)
    waf = WafPageData.new(Org.find(orgs(:acme).id), [@alpha, @beta], manage: true, show_ips: show_ips, now: NOW)

    TrafficPageData.new([@alpha, @beta], params, waf: waf, show_ips: show_ips, now: NOW).logs
  end

  def paths(search = nil, **params) = logs(log_query: search, **params).entries.map(&:path)

  test "the search reads the syntax of Elasticsearch" do
    {
      "status:403" => %w[/.git/config],
      "status:>=429" => %w[/login /api_v1],
      "status:[400 TO 499]" => %w[/login /.git/config],
      "status:[500 TO *]" => %w[/api_v1],
      "status:4xx" => %w[/login /.git/config],
      "status:4*" => %w[/login /.git/config],
      "status:(403 OR 500)" => %w[/api_v1 /.git/config],
      "path:/.git*" => %w[/.git/config],
      "path:/" => %w[/],
      'path:"/login"' => %w[/login],
      "path:/api_v?" => %w[/api_v1],
      "path:/apiXv1" => [],
      "path:/*_*" => %w[/api_v1],
      "waf:blocked" => %w[/.git/config],
      "waf:recorded" => %w[/api_v1],
      "NOT waf:passed" => %w[/login /api_v1 /.git/config],
      'rule:"outside brazil"' => %w[/login /api_v1],
      "rule:*scan*" => %w[/api_v1 /.git/config],
      "rule:nobody" => [],
      "country:Netherlands" => %w[/.git/config],
      "country:br" => %w[/],
      "-country:BR" => %w[/login /api_v1 /.git/config],
      "country:unknown" => %w[/login],
      "browser:unknown" => %w[/.git/config],
      "ip:85.11.*" => %w[/.git/config],
      "server:#{@beta.name}" => %w[/login],
      "method:post" => %w[/api_v1],
      "ms:>1000" => %w[/api_v1],
      "config" => %w[/.git/config],
      "429" => %w[/login],
      "status:500 country:US" => %w[/api_v1],
      "status:500 and not country:US" => [],
      "status:500 OR path:/login AND country:BR" => %w[/api_v1],
      "(status:500 OR path:/login) && host:api*" => %w[/api_v1],
      "" => %w[/login /api_v1 /.git/config /]
    }.each { |search, expected| assert_equal expected, paths(search), search }
  end

  test "a search that cannot be read finds nothing and says what is wrong" do
    {
      "colour:red" => 'no field "colour"', "status:abc" => "needs a number", "path:>3" => "works with",
      "waf:maybe" => "blocked, slowed", "(status:200" => "not closed", "status:200)" => "too many", "status:" => "",
      '"open' => "quote", "a AND" => "missing at the end", "country:Narnia" => "no country", "ip:10.0.0.0/8" => "Use a *",
      "status:[400]" => "Write a range", "OR" => "missing", "status:(path:/)" => "values only"
    }.each do |search, message|
      table = logs(log_query: search)

      assert_match message, table.error.to_s, search
      assert table.error.present?, search
      assert_equal [0, []], [table.total, table.entries], search
    end
  end

  test "text from the box is never SQL" do
    ["'; DROP TABLE traffic_requests; --", "path:'%'", 'host:"x\' OR 1=1 --"', "%", "path:_"].each { |search| assert_empty paths(search), search }
    assert_equal 5, TrafficRequest.count
  end

  test "who may not read addresses cannot find out about one" do
    assert_match 'no field "ip"', logs(show_ips: false, log_query: "ip:85.11.167.51").error
    assert_empty paths("85.11.167.51", show_ips: false)
    assert_not_includes logs(show_ips: false).fields, "ip"
    assert_equal "-time", logs(show_ips: false, sort: "ip").sort, "the order would tell too"
  end

  def tags(search) = TrafficQueryTerms.new(search).map { |term| [term.field, term.condition, term.values] }

  test "a search is cut into tags somebody can read" do
    {
      "status:403" => [["status", "is", ["403"]]],
      "-status:4xx" => [["status", "is_not", ["4xx"]]],
      "status:>=400 AND path:/.git*" => [["status", "gte", ["400"]], ["path", "starts", ["/.git"]]],
      "path:*admin*" => [["path", "contains", ["admin"]]],
      'NOT rule:"Outside Brazil"' => [["rule", "is_not", ["Outside Brazil"]]],
      'status:(403 OR 429) "a b"' => [["status", "is", %w[403 429]], [nil, "contains", ["a b"]]],
      'path:*a\\ \\*b*' => [["path", "contains", ["a *b"]]],
      "status:[400 TO 499]" => [[nil, nil, []]],
      "path:/a*b" => [[nil, nil, []]],
      "" => []
    }.each { |search, expected| assert_equal expected, tags(search), search }
  end

  test "the tags put together are the same search" do
    ["status:>=400 AND path:/.git*", "a OR b", 'status:(403 OR 429)  -rule:"Outside Brazil" NOT waf:passed', "(a OR b) c"].each do |search|
      again = logs(log_query: logs(log_query: search).terms.map(&:text).join(" "))

      assert_equal logs(log_query: search).total, again.total, search
      assert_nil again.error
    end

    assert_equal ["(status:500 OR path:/login)"], logs(log_query: "status:500 OR path:/login").terms.map(&:text)
  end

  test "taking one tag away keeps the others, and only the wrong one is marked" do
    table = logs(log_query: "status:403 colour:red path:/x")

    assert_equal "status:403 path:/x", table.without(table.terms.second)
    assert_equal [false, true, false], table.terms.map { |term| term.error.present? }
    assert_equal ['"open'], logs(log_query: '"open').terms.map(&:text)
  end

  test "a backslash makes a sign mean itself" do
    hit("star", path: "/a*b", at: 5)
    hit("other", path: "/axb", at: 4)

    assert_equal %w[/axb /a*b], paths("path:/a*b")
    assert_equal %w[/a*b], paths('path:/a\\*b')
    assert_equal %w[/a*b], paths('path:"/a*b"')
  end

  test "the menu offers the values these requests have, the most frequent first" do
    hit("again", path: "/login", at: 5)

    assert_equal ["/login", "/login", 2], logs.suggestions("path", "").first
    assert_equal ["/.git/config"], logs.suggestions("path", "git").map(&:first)
    assert_equal ["/login"], logs(log_query: "status:429").suggestions("path", "").map(&:first), "only what still finds something"
    assert_equal [["blocked", "Blocked", 1]], logs.suggestions("waf", "bloc")
    assert_equal ["NL", "Netherlands", 1], logs.suggestions("country", "nether").first
    assert_equal [["JP", "Japan", 0]], logs.suggestions("country", "japan")
    assert_includes logs.suggestions("country", ""), ["unknown", "Unknown", 1]
    assert_includes logs.suggestions("browser", ""), ["unknown", "Unknown", 1]
    assert_equal ["A scanner", "Outside Brazil"], logs.suggestions("rule", "").map(&:first)
    assert_equal ["403"], logs.suggestions("status", "403").map(&:first)
    assert_empty logs.suggestions("path", "%")
    assert_empty logs.suggestions("payload", "")
    assert_empty logs(show_ips: false).suggestions("ip", "")
  end

  test "whatever the menu offers can be searched" do
    TrafficQueryTerms::FIELDS.each_key do |field|
      logs.suggestions(field, "").each do |value, label, count|
        table = logs(log_query: %(#{field}:"#{value}"))

        assert_nil table.error, "#{field} #{label}"
        assert_equal count, table.total, "#{field} #{label}" if count
      end
    end
  end

  test "the numbers are of the range, the filters and the search" do
    counts = ->(**params) { logs(**params).results.values_at("block", "slow_down", "record", "passed").map(&:to_i) }

    assert_equal [1, 1, 1, 1], counts.call
    assert_equal [1, 1, 1, 2], counts.call(range: "6h")
    assert_equal [0, 1, 0, 0], counts.call(range: "custom", from: (NOW - 25.minutes).iso8601, until: NOW.iso8601)
    assert_equal [1, 0, 0, 0], counts.call(country: "NL")
    assert_equal [0, 1, 1, 0], counts.call(log_query: "status:>403")
    assert_equal [0, 1, 1, 0], counts.call(log_query: "status:>403", waf: "record"), "it ignores its own filter"
    assert_equal 1, logs(log_query: "status:>403", waf: "record").total
  end

  test "the order is of the whole range and not of the page" do
    12.times { |index| hit("many#{index}", path: "/many", ms: 50 + index, at: 1) }

    assert_equal "/api_v1", paths(sort: "-ms").first
    assert_equal [1, 5, 20], logs(sort: "ms").entries.first(3).map(&:ms)
    assert_equal %w[/ /.git/config /api_v1 /login], paths("-path:/many", sort: "path")
    assert_equal ["A scanner", "Outside Brazil", "Outside Brazil"], logs(sort: "rule").entries.first(3).map(&:rule)
    assert_equal ["Outside Brazil", "Outside Brazil", "A scanner", nil], logs(sort: "-rule").entries.first(4).map(&:rule)
    assert_equal %w[block slow_down record passed], logs(sort: "waf").entries.first(4).map(&:result)
    assert_equal "/login", logs(log_query: "-path:/many", sort: "-country").entries.last.path, "no country goes last"
  end

  test "every order works, and one that does not exist is the default" do
    TrafficLogs::SORTS.each_key { |column| assert_equal 4, logs(sort: column).entries.size, column }

    ["nonsense", "ts_epoch; DROP TABLE x", nil].each { |sort| assert_equal "-time", logs(sort: sort).sort }
  end

  test "a click on a column orders by it, and the next one turns it around" do
    assert_equal ["-status", "path", "time"], %w[status path time].map { |column| logs.next_sort(column) }
    assert_equal "status", logs(sort: "-status").next_sort("status")
    assert_equal "-status", logs(sort: "status").next_sort("status")
  end

  test "pages cover everything once, and one past the end is the last" do
    20.times { |index| hit("many#{index}", path: "/#{index}", at: 1) }
    pages = (1..3).map { |page| paths(page: page) }

    assert_equal [10, 10, 4], pages.map(&:size)
    assert_equal 24, pages.flatten.uniq.size
    assert_equal pages.last, paths(page: 99)
    assert_equal pages.first, paths(page: -1)
    assert_equal 24, paths(rows: 25).size
    assert_equal 10, paths(rows: 9999).size
  end

  test "the state of the table keeps only what is not the default" do
    assert_empty logs(sort: "-time", rows: 10, page: 2).query
    assert_equal({log_query: "a", sort: "path", rows: 25, page: 3}, logs(log_query: " a ", sort: "path", rows: 25).query(page: 3))
  end
end
