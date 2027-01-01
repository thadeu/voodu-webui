# frozen_string_literal: true

require "test_helper"
require "traffic_test_helper"

class TrafficDigestServiceTest < ActiveSupport::TestCase
  include TrafficTestHelper

  fixtures :orgs, :servers

  NOW = Time.utc(2026, 12, 26, 12, 30)

  setup do
    clear_traffic
    @server = servers(:alpha)
  end

  teardown { clear_traffic }

  def deliver(*lines) = record_traffic(@server, *lines, now: NOW)

  def totals = TrafficHour.order(:ts_epoch).pluck(:response, :requests, :bytes)

  test "the same delivery twice leaves the same requests and the same totals" do
    lines = [
      traffic_line("a", at: NOW - 10.minutes, bytes: 100),
      traffic_line("b", at: NOW - 9.minutes, bytes: 50),
      traffic_line("c", at: NOW - 8.minutes, status: 404, bytes: 7)
    ]

    2.times { deliver(*lines) }

    assert_equal 3, TrafficRequest.count
    assert_equal [["2xx", 2, 150], ["4xx", 1, 7]], totals.sort
    assert_equal 3, TrafficDay.where(host: nil, country: nil, response: nil).sum(:visitors)
  end

  test "the use of this console is not a visit, and who knocks at its door is" do
    @server.org.update!(waf: {"hosts" => ["console.test"]})
    other_org = orgs(:globex).short_id
    lines = {
      "page" => ["console.test", "/#{@server.org.short_id}/abc123/traffic"], "colleague" => ["console.test", "/#{other_org}"],
      "socket" => ["console.test", "/cable"], "sign-in" => ["console.test", "/sign-in"], "scan" => ["console.test", "/.env"],
      "no such org" => ["console.test", "/Zz9Zz9Zz/x"], "another site" => ["shop.test", "/#{other_org}/x"]
    }.map { |id, (host, path)| traffic_line(id, at: NOW - 5.minutes, host: host, path: path) }

    deliver(*lines)
    assert_equal ["another site", "no such org", "scan", "sign-in"], TrafficRequest.pluck(:request_id).sort
    assert_equal 4, TrafficHour.sum(:requests)

    TrafficSetting.for_update(@server).change!("ignore_console" => false)
    deliver(*lines)
    assert_equal 7, TrafficRequest.count
  end

  test "a later delivery adds to the hour instead of replacing it" do
    deliver(traffic_line("a", at: NOW - 10.minutes))
    deliver(traffic_line("b", at: NOW - 5.minutes))

    assert_equal [["2xx", 2, 200]], totals
  end

  test "one id twice in a delivery is one request, and the last line wins" do
    deliver(traffic_line("a", at: NOW - 5.minutes, status: 200), traffic_line("a", at: NOW - 5.minutes, status: 500))

    assert_equal [500], TrafficRequest.pluck(:status)
    assert_equal [["5xx", 1, 100]], totals
  end

  test "two servers with the same request id do not touch each other" do
    deliver(traffic_line("a", at: NOW - 5.minutes))
    record_traffic(servers(:beta), traffic_line("a", at: NOW - 5.minutes), now: NOW)

    assert_equal [servers(:alpha).id, servers(:beta).id].sort, TrafficRequest.pluck(:server_id).sort
    assert_equal 2, TrafficHour.sum(:requests)
  end

  test "an address older than its window never enters, the request does" do
    deliver(traffic_line("old", at: NOW - 25.hours), traffic_line("new", at: NOW - 23.hours))

    assert_equal({"old" => nil, "new" => "203.0.113.7"}, TrafficRequest.pluck(:request_id, :ip).to_h)
    assert_no_match(/203\.0\.113\.7/, TrafficRequest.find_by(request_id: "old").payload)
  end

  test "the windows of the server decide, not the defaults" do
    TrafficSetting.create!(server: @server, payload: {"wanted" => {"ip_hours" => 1, "request_days" => 1}})

    deliver(
      traffic_line("two-hours", at: NOW - 2.hours),
      traffic_line("two-days", at: NOW - 2.days)
    )

    assert_equal [["two-hours", nil]], TrafficRequest.pluck(:request_id, :ip)
  end

  test "a request older than the server keeps is dropped" do
    deliver(traffic_line("a", at: NOW - 8.days))

    assert_equal 0, TrafficRequest.count
    assert_equal 0, TrafficHour.count
  end

  # Past the retention the rows of an hour go away a few at a time. Counting
  # again from what is left would shrink history.
  test "a total never shrinks because its requests were already deleted" do
    at = NOW - 6.days
    deliver(*Array.new(5) { |i| traffic_line("r#{i}", at: at + i.minutes) })
    TrafficRequest.where(request_id: %w[r0 r1 r2]).delete_all

    TrafficRollup.call(server_id: @server.id, epochs: [at.to_i], keep_from: NOW)

    assert_equal 5, TrafficHour.sum(:requests)
    assert_equal 5, TrafficDay.where(host: nil, country: nil, response: nil).sum(:visitors)
  end

  test "a total inside the retention follows its requests down" do
    deliver(traffic_line("a", at: NOW - 5.minutes), traffic_line("b", at: NOW - 5.minutes))
    TrafficRequest.where(request_id: "a").delete_all

    TrafficRollup.call(server_id: @server.id, epochs: [(NOW - 5.minutes).to_i], keep_from: NOW - 7.days)

    assert_equal 1, TrafficHour.sum(:requests)
  end

  test "unique visitors are kept for every combination of filters" do
    deliver(
      traffic_line("a", at: NOW - 3.minutes, visitor: "ana", country: "BR"),
      traffic_line("b", at: NOW - 2.minutes, visitor: "ana", country: "BR", host: "api.example.com"),
      traffic_line("c", at: NOW - 1.minute, visitor: "bob", country: "US", status: 500)
    )

    unique = ->(**where) { TrafficDay.where({host: nil, country: nil, response: nil}.merge(where)).sum(:visitors) }

    assert_equal 2, unique.call
    assert_equal 1, unique.call(country: "BR")
    assert_equal 2, unique.call(host: "shop.example.com")
    assert_equal 1, unique.call(response: "5xx")
    assert_equal 0, unique.call(country: "BR", response: "5xx")
  end

  test "statuses outside the four families are counted apart, not lost" do
    deliver(traffic_line("a", at: NOW - 1.minute, status: 101), traffic_line("b", at: NOW - 1.minute, status: 0))

    assert_equal [["other", 2, 200]], totals
  end

  test "bad lines are skipped and the good ones stay" do
    good = traffic_line("ok", at: NOW - 1.minute).to_json
    broken = ["{not json", "[]", "null", traffic_line("no-host", at: NOW, host: nil).to_json,
      good.sub('"ok"', '"bad-time"').sub(/"ts":"[^"]+"/, '"ts":"yesterday"'), ""]

    ingest_traffic(@server, [*broken, good].join("\n"), now: NOW)

    assert_equal ["ok"], TrafficRequest.pluck(:request_id)
  end

  # What Faraday and a file read in binary give back.
  test "a path with accents survives a body tagged as binary" do
    ingest_traffic(@server, traffic_line("a", at: NOW - 1.minute, path: "/preços/café").to_json.b, now: NOW)

    assert_equal ["/preços/café"], TrafficRequest.pluck(:path)
  end

  test "more lines than one batch are all counted once" do
    size = TrafficDigestService::BATCH_SIZE + 25
    deliver(*Array.new(size) { |i| traffic_line("r#{i}", at: NOW - 1.minute) })

    assert_equal size, TrafficRequest.count
    assert_equal size, TrafficHour.sum(:requests)
  end

  test "a server that is gone receives nothing" do
    assert_equal 0, TrafficDigestService.from_io(io: StringIO.new(traffic_line("a", at: NOW).to_json), server_id: 0)
    assert_equal 0, TrafficRequest.count
  end

  test "the digest job routes a traffic folder here and removes it" do
    folder = Rails.root.join("storage", "poller", "traffic", SecureRandom.hex(8))
    FileUtils.mkdir_p(folder)
    File.write(folder.join("data.ndjson"), traffic_line("a", at: Time.current).to_json)
    digest = PollerDigest.create!(server_id: @server.id, sync_hash: folder.basename.to_s, type: "traffic")

    PollerDigestJob.perform_now(digest.id)

    assert_equal ["a"], TrafficRequest.pluck(:request_id)
    assert_not folder.exist?, "the folder holds addresses: it goes as soon as it is read"
  ensure
    FileUtils.rm_rf(folder)
  end
end
