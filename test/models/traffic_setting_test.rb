# frozen_string_literal: true

require "test_helper"

class TrafficSettingTest < ActiveSupport::TestCase
  fixtures :orgs, :servers

  NOW = Time.utc(2026, 12, 26, 12)

  setup { @setting = TrafficSetting.for_update(servers(:alpha)) }

  test "only what was touched is laid over what the server has now" do
    @setting.change!("ip_hours" => 1)
    @setting.answered!({"settings" => {"version" => 7, "enabled" => true, "request_days" => 3, "newer_option" => "x"}})

    desired = @setting.desired

    assert_equal [8, true, 3, 1], desired.values_at("version", "enabled", "request_days", "ip_hours")
    assert_equal "x", desired["newer_option"], "an option this console does not know is not lost"
  end

  test "the option that is only ours is never sent" do
    @setting.change!("hourly_days" => 90)

    assert_empty @setting.wanted
    assert_equal 90.days, @setting.hourly_window
    assert_not @setting.desired.key?("hourly_days")
  end

  test "a shorter window starts here before the server answers" do
    @setting.answered!({"settings" => {"ip_hours" => 24}})
    @setting.change!("ip_hours" => 1)

    assert_equal 1.hour, @setting.ip_window
  end

  test "a change made while another was on its way is still due" do
    @setting.change!("ip_hours" => 1, "enabled" => true)
    sent = @setting.wanted
    @setting.change!("ip_hours" => 168)

    @setting.accepted!({"ip_hours" => 1, "enabled" => true}, sent: sent)

    assert_equal({"ip_hours" => 168}, @setting.wanted)
  end

  test "each refusal waits longer, up to an hour, and a new choice starts over" do
    @setting.change!("enabled" => true)
    waits = Array.new(7) do
      @setting.refused!("no", now: NOW)
      (Time.iso8601(@setting.status.dig("push", "retry_at")) - NOW) / 60
    end

    assert_equal [2, 4, 8, 16, 32, 60, 60], waits
    assert_not @setting.push_due?(now: NOW + 59.minutes)
    assert @setting.push_due?(now: NOW + 60.minutes)

    @setting.change!("enabled" => false)

    assert @setting.push_due?(now: NOW)
    assert_nil @setting.push_error
  end

  test "not storing addresses means none is accepted here either" do
    @setting.change!("ip_mode" => "off")

    assert_equal 0, @setting.ip_window
  end
end
