# frozen_string_literal: true

require "test_helper"
require "traffic_test_helper"

class TrafficSweepTest < ActiveSupport::TestCase
  include TrafficTestHelper

  fixtures :orgs, :servers

  NOW = Time.utc(2026, 12, 26, 12, 30)

  setup do
    clear_traffic
    @server = servers(:alpha)
    @folders = Pathname.new(Dir.mktmpdir)
  end

  teardown do
    clear_traffic
    FileUtils.rm_rf(@folders)
  end

  def sweep(now) = TrafficSweep.call(now: now, folders: @folders)

  test "an address goes 24 hours after the request and the rest of it stays" do
    record_traffic(@server, traffic_line("a", at: NOW), now: NOW)

    sweep(NOW + 23.hours)
    assert_equal ["203.0.113.7"], TrafficRequest.pluck(:ip)

    sweep(NOW + 24.hours + 1.minute)
    row = TrafficRequest.sole

    assert_nil row.ip
    assert_no_match(/203\.0\.113\.7/, row.payload)
    assert_equal ["shop.example.com", "BR", 200], [row.host, row.country, row.status]
  end

  test "the window of each server is its own" do
    TrafficSetting.create!(server: servers(:beta), payload: {"wanted" => {"ip_hours" => 1}})
    [@server, servers(:beta)].each { |server| record_traffic(server, traffic_line("a", at: NOW), now: NOW) }

    sweep(NOW + 2.hours)

    assert_equal [@server.id], TrafficRequest.with_ip.pluck(:server_id)
  end

  test "requests go after a week and their totals stay a month" do
    record_traffic(@server, traffic_line("a", at: NOW), now: NOW)

    sweep(NOW + 7.days + 1.minute)
    assert_equal 0, TrafficRequest.count
    assert_equal 1, TrafficHour.sum(:requests)

    sweep(NOW + 31.days)
    assert_equal 0, TrafficHour.count
    assert_equal 0, TrafficDay.count
  end

  test "a server that left takes its traffic with it" do
    record_traffic(@server, traffic_line("a", at: NOW), now: NOW)
    TrafficRequest.update_all(server_id: 999_999)
    TrafficHour.update_all(server_id: 999_999)

    sweep(NOW)

    assert_equal 0, TrafficRequest.count
    assert_equal 0, TrafficHour.count
  end

  test "a digest folder that nobody read does not outlive the addresses in it" do
    old, fresh = %w[old fresh].map { |name| @folders.join(name).tap(&:mkpath) }
    FileUtils.touch(old, mtime: NOW - 25.hours)
    FileUtils.touch(fresh, mtime: NOW - 1.hour)

    sweep(NOW)

    assert_not old.exist?
    assert fresh.exist?
  end

  test "the metrics database overwrites what it deletes" do
    assert_equal 1, TrafficRequest.connection.select_value("PRAGMA secure_delete")
  end
end

# Outside the transaction every other test runs in: what is checked is the file.
class TrafficSweepFileTest < ActiveSupport::TestCase
  include TrafficTestHelper

  self.use_transactional_tests = false

  fixtures :orgs, :servers

  setup { clear_traffic }
  teardown { clear_traffic }

  # "Deleted" has to be true of the disk, not only of the query.
  test "nothing of a deleted address is left in the database files" do
    needle = "198.51.100.231"
    file = TrafficRequest.connection_db_config.database
    on_disk = -> { Dir["#{file}*"].any? { |path| File.binread(path).include?(needle) } }

    record_traffic(servers(:alpha), traffic_line("a", at: 1.minute.ago, ip: needle))
    assert on_disk.call, "the test proves nothing if the address was never written"

    TrafficSweep.call(now: 25.hours.from_now, folders: "/nonexistent")

    assert_equal 1, TrafficRequest.count
    assert_not on_disk.call
  end
end
