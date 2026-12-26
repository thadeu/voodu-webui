# frozen_string_literal: true

require "test_helper"
require "traffic_test_helper"

class TrafficPageDataTest < ActiveSupport::TestCase
  include TrafficTestHelper

  fixtures :orgs, :servers

  NOW = Time.utc(2026, 12, 26, 12, 30)

  setup do
    clear_traffic
    @alpha = servers(:alpha)
    @beta = servers(:beta)
    travel_to NOW
  end

  teardown do
    travel_back
    clear_traffic
  end

  def page(show_ips: true, servers: [@alpha, @beta], **params)
    TrafficPageData.new(servers, params, show_ips: show_ips, now: NOW)
  end

  def record(server = @alpha, id: SecureRandom.hex(4), at: NOW - 1.hour, **fields)
    record_traffic(server, traffic_line(id, at: at, **fields), now: [at + 1.minute, NOW].min)
  end

  def kpi(data, label) = data.kpis.find { |card| card[:label] == label }

  def counts(rows) = rows.to_h { |row| [row.label, row.count] }

  test "two servers are added up, and one is not" do
    record(@alpha)
    2.times { record(@beta) }

    assert_equal 3, page.total
    assert_equal 1, page(servers: [@alpha]).total
  end

  test "every filter narrows the total by its own field" do
    record(host: "a.example.com", country: "US", status: 503, path: "/x", ip: "198.51.100.1", browser: "curl", os: "Linux", device: "bot")
    2.times { record }

    {
      host: "a.example.com", country: "US", response: "5xx", path: "/x", ip: "198.51.100.1",
      browser: "curl", os: "Linux", device: "bot"
    }.each { |dimension, value| assert_equal 1, page(dimension => value).total, "filter #{dimension}" }

    assert_equal 0, page(country: "US", path: "/").total, "filters add up with AND"
  end

  test "a list keeps its other rows when the page is filtered by it" do
    record(country: "US")
    2.times { record(country: "BR") }

    rows = page(country: "US").countries

    assert_equal({"Brazil" => 2, "United States" => 1}, counts(rows))
    assert_equal [true, false], rows.map(&:dimmed)
    assert_equal ["United States"], rows.select(&:selected).map(&:label)
  end

  test "the other lists do follow the filter" do
    record(country: "US", path: "/us")
    record(country: "BR", path: "/br")

    assert_equal({"/us" => 1}, counts(page(country: "US").list(:path)))
  end

  test "a request with no country is Unknown, and filtering by it finds it" do
    record(country: nil)
    record

    assert_equal 1, counts(page.countries)["Unknown"]
    assert_equal 1, page(country: "unknown").total
  end

  test "the parts of the bars add up to the total" do
    [200, 301, 404, 500, 101].each { |status| record(status: status) }
    data = page

    assert_equal 5, data.total
    assert_equal 5, data.bars.sum { |bar| bar[:total] }
    assert_equal 5, data.responses.sum(&:count)
    assert_includes data.responses.map(&:label), "Other"
  end

  test "each request is on the bar of its hour" do
    record(at: NOW - 23.hours)
    record(at: NOW - 1.minute)

    bars = page.bars

    assert_equal [1, 1], [bars.first[:total], bars.last[:total]]
    assert_equal 24, bars.size
  end

  test "a rate ignores the response filter and the counts follow it" do
    3.times { record }
    record(status: 500)

    data = page(response: "2xx")

    assert_equal "3", kpi(data, "Requests")[:title]
    assert_equal "25.0%", kpi(data, "5xx rate")[:value]
  end

  test "no request at all is zeros, never NaN" do
    [page, page(range: "7d"), page(range: "30d"), page(country: "JP")].each do |data|
      text = [data.kpis, data.bars, data.responses, data.countries, data.hosts].inspect

      assert_no_match(/NaN|Infinity/, text)
      assert data.empty?
    end
  end

  test "visitors are unique people, not requests" do
    3.times { record(visitor: "ana") }
    record(visitor: "bob")

    assert_equal "2", kpi(page, "Visitors")[:title]
  end

  test "past a day the visitors are the sum of each day, in both sources" do
    2.times { |day| 2.times { record(at: NOW - 1.minute - day.days, visitor: "ana-day-#{day}") } }

    assert_equal "2", kpi(page(range: "7d"), "Visitors")[:title]
    assert_equal "2", kpi(page(range: "30d"), "Visitors")[:title]
    assert_match(/each day/, kpi(page(range: "7d"), "Visitors")[:delta][:text])
  end

  test "30 days counts days that lost their requests" do
    record(at: NOW - 20.days)
    record
    TrafficSweep.call(now: NOW, folders: "/nonexistent")

    assert_equal 1, TrafficRequest.count
    assert_equal 1, page(range: "7d").total
    assert_equal 2, page(range: "30d").total
  end

  test "30 days filters by host, country and response" do
    record(host: "a.example.com", country: "US", status: 500)
    record

    assert_equal 1, page(range: "30d", host: "a.example.com").total
    assert_equal 1, page(range: "30d", country: "US", response: "5xx").total
    assert_equal({"a.example.com" => 1, "shop.example.com" => 1}, page(range: "30d").hosts.to_h { |row| row.values_at(:host, :requests) })
  end

  test "a filter the totals cannot answer is set aside and named" do
    record(path: "/x")
    record

    data = page(range: "30d", path: "/x", country: "BR")

    assert_equal({path: "/x"}, data.inactive_filters)
    assert_equal({country: "BR"}, data.filters)
    assert_equal 2, data.total
    assert_equal "/x", data.query[:path], "going back to a shorter range applies it again"
  end

  test "7 days reads the totals on a server that keeps requests for less" do
    TrafficSetting.create!(server: @alpha, payload: {"wanted" => {"request_days" => 1}})
    data = page(range: "7d", path: "/x")

    assert data.hourly?
    assert_equal({path: "/x"}, data.inactive_filters)
    assert_empty data.list(:path)
    assert_not page(range: "24h").hourly?
  end

  test "the comparison is against the same length of time before" do
    record(at: NOW - 50.hours)
    4.times { record(at: NOW - 30.hours) }
    2.times { record }

    assert_equal "↓ 50.0%", kpi(page, "Requests")[:delta][:text]
  end

  test "without a full period before there is no comparison" do
    record(at: NOW - 30.hours)
    record

    assert_nil kpi(page, "Requests")[:delta]
  end

  test "a rate that goes up is bad news, requests that go up are not" do
    record(at: NOW - 50.hours)
    record(at: NOW - 30.hours)
    record
    record(status: 500)
    3.times { record }

    data = page

    assert kpi(data, "5xx rate")[:delta][:bad]
    assert_match(/↑ 20\.0 points/, kpi(data, "5xx rate")[:delta][:text])
    assert_not kpi(data, "Requests")[:delta][:bad]
  end

  test "who may not read addresses gets none, not even by asking" do
    record(ip: "198.51.100.9")
    record

    data = page(show_ips: false, ip: "198.51.100.9")

    assert_empty data.list(:ip)
    assert_not_includes data.list_dimensions, :ip
    assert_empty data.filters, "the filter would confirm whether an address was here"
    assert_equal 2, data.total
  end

  test "a value that means nothing is not a filter" do
    record

    assert_empty page(response: "9xx", host: ["a"], path: "x" * 501, country: "").filters
  end

  test "a plan with three days shows only the last 24 hours" do
    data = TrafficPageData.new([@alpha], {range: "7d"}, retention_days: 3, now: NOW)

    assert_equal "24h", data.range.key
    assert_not data.range_allowed?(TrafficPageData::RANGES["30d"])
  end

  test "a day of the chart is a day in the time zone of the org" do
    servers(:alpha).org.update!(timezone: "America/Sao_Paulo")
    Current.org = servers(:alpha).org
    WebTime.clear_request_cache

    assert_equal Time.utc(2026, 12, 26, 3), page(range: "30d").starts.last.to_time.utc
    assert_equal Time.utc(2026, 12, 26, 9), page(range: "7d").starts.last.to_time.utc
  ensure
    Current.org = nil
    WebTime.clear_request_cache
  end

  test "toggling the same value removes it and keeps the others" do
    data = page(country: "US", host: "a.example.com", range: "7d")

    assert_equal({range: "7d", host: "a.example.com"}, data.toggle(:country, "US"))
    assert_equal "BR", data.toggle(:country, "BR")[:country]
  end

  test "each state of a server has its own notice, and a healthy one has none" do
    report = {"settings" => {"enabled" => true}}
    setting = TrafficSetting.create!(server: @alpha)
    kinds = -> { page(servers: [@alpha.reload]).notices.map { |notice| notice[:kind] } }

    assert_equal ["waiting"], kinds.call

    setting.answered!(report)
    assert_empty kinds.call

    setting.answered!({"settings" => {"enabled" => false}})
    assert_equal ["off"], kinds.call

    setting.answered!(report.merge("router_error" => "404"))
    assert_equal ["router_outdated"], kinds.call

    setting.unanswered!("no_scope", "missing scope")
    assert_equal ["no_scope"], kinds.call
  end

  test "a server that went down says since when" do
    setting = TrafficSetting.create!(server: @alpha)
    setting.answered!({"settings" => {"enabled" => true}}, now: NOW - 2.hours)
    setting.unanswered!("unreachable", "timeout")

    notice = page(servers: [@alpha.reload]).notices.sole

    assert_equal NOW - 2.hours, notice[:since]
  end
end
