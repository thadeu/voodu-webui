# frozen_string_literal: true

require "test_helper"
require "traffic_test_helper"

class TrafficErasureTest < ActiveSupport::TestCase
  include TrafficTestHelper

  fixtures :orgs, :servers

  NOW = Time.utc(2026, 12, 26, 12, 30)
  IP = "203.0.113.7"

  # Records what it was asked, and fails while `down`.
  class FakeClient
    attr_accessor :down
    attr_reader :asked

    def initialize = @asked = []

    def forget_traffic_ip(ip) = answer([:forget, ip])

    def clear_traffic = answer([:clear])

    private

    def answer(call)
      raise Voodu::Client::TransportError, "down" if down

      asked << call
    end
  end

  setup do
    clear_traffic
    @server = servers(:alpha)
    @client = FakeClient.new
    @folders = Pathname.new(Dir.mktmpdir)
  end

  teardown do
    clear_traffic
    FileUtils.rm_rf(@folders)
  end

  def ask(now: NOW, **erasure) = TrafficErasure.ask(@server, now: now, **erasure)

  def run_at(now) = TrafficErasure.new(TrafficSetting.of(@server), now: now, folders: @folders).run(@client)

  def pending = TrafficErasure.new(TrafficSetting.of(@server)).pending

  test "one address goes at once, with the visitor it leads to, and the request stays" do
    record_traffic(@server, traffic_line("a", at: NOW - 60), traffic_line("b", at: NOW - 60, ip: "198.51.100.1"), now: NOW)
    record_traffic(servers(:beta), traffic_line("c", at: NOW - 60), now: NOW)

    ask(kind: "ip", ip: IP)

    mine = TrafficRequest.where(server_id: @server.id).order(:request_id)
    assert_equal [[nil, nil], ["198.51.100.1", "v-b"]], mine.pluck(:ip, :visitor)
    assert_equal IP, TrafficRequest.find_by(server_id: servers(:beta).id).ip, "another server was not chosen"
    assert_equal 2, TrafficHour.where(server_id: @server.id).sum(:requests)
  end

  test "a server that is down is asked until it answers, and once" do
    ask(kind: "ip", ip: IP)
    @client.down = true
    3.times { |i| assert_raises(Voodu::Client::TransportError) { run_at(NOW + i.minutes) } }
    assert_equal 1, pending.size

    @client.down = false
    run_at(NOW + 1.hour)
    run_at(NOW + 1.hour + 1.minute)

    assert_equal [[:forget, IP]], @client.asked
  end

  # The poller read the line a moment before the server deleted it.
  test "a delivery that was on its way is cleaned too, and then the address leaves the list" do
    ask(kind: "ip", ip: IP)
    run_at(NOW)
    record_traffic(@server, traffic_line("late", at: NOW - 60), now: NOW)

    run_at(NOW + 4.minutes)
    assert_equal [IP], TrafficRequest.pluck(:ip)

    run_at(NOW + 5.minutes)
    assert_equal [nil], TrafficRequest.pluck(:ip)
    assert_no_match IP, TrafficSetting.of(@server).attributes.to_s
  end

  test "everything goes, totals included, and what came after stays and is counted" do
    record_traffic(@server, traffic_line("old", at: NOW - 3.days), traffic_line("now", at: NOW - 60), now: NOW)
    ask(kind: "all")

    assert_equal [0, 0, 0], [TrafficRequest, TrafficHour, TrafficDay].map(&:count)

    record_traffic(@server, traffic_line("new", at: NOW + 60), now: NOW + 120)
    run_at(NOW)
    run_at(NOW + 5.minutes)

    assert_equal ["new"], TrafficRequest.pluck(:request_id)
    assert_equal 1, TrafficHour.sum(:requests)
    assert_equal [[:clear]], @client.asked
    assert_empty pending
  end

  test "a failed delivery that holds the address loses its file, and another does not" do
    held, other, foreign = %w[a b c].map do |letter|
      hash = letter * 16
      server_id = (letter == "c") ? servers(:beta).id : @server.id
      PollerDigest.create!(server_id: server_id, type: "traffic", sync_hash: hash, status: "failed")

      @folders.join(hash).tap(&:mkpath)
    end
    held.join("data.ndjson").write(traffic_line("a", at: NOW).to_json)
    other.join("data.ndjson").write(traffic_line("b", at: NOW, ip: "203.0.113.77").to_json)
    foreign.join("data.ndjson").write(traffic_line("c", at: NOW).to_json)
    [held, other, foreign].each { |folder| FileUtils.touch(folder, mtime: NOW - 1.hour) }

    ask(kind: "ip", ip: IP)
    run_at(NOW)
    run_at(NOW + 5.minutes)

    assert_equal [false, true, true], [held, other, foreign].map(&:exist?)
  end

  test "asking twice is one deletion" do
    2.times { ask(kind: "ip", ip: IP) }

    assert_equal 1, pending.size
  end

  test "an address is written as the server writes it" do
    {
      " 203.0.113.7 " => IP, "::ffff:203.0.113.7" => IP, "2001:DB8:0:0::1" => "2001:db8::1",
      "203.0.113.0/24" => nil, "nobody" => nil, "" => nil, nil => nil
    }.each { |typed, expected| assert_equal [expected], [TrafficErasure.normalize(typed)], typed.inspect }
  end
end
