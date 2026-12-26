# frozen_string_literal: true

require "test_helper"

class TrafficSyncServerJobTest < ActiveSupport::TestCase
  fixtures :orgs, :servers

  URL = %r{\Ahttp://10\.0\.0\.1:8687/api/pat/v1/traffic\z}

  setup { @server = servers(:alpha) }

  def sync = TrafficSyncServerJob.perform_now(@server.id)

  def setting = TrafficSetting.of(@server)

  def answer(status, body = {}) = stub_request(:get, URL).to_return(status: status, body: body.to_json, headers: {"content-type" => "application/json"})

  test "the answer of the server is kept, and with it the moment" do
    answer(200, status: "ok", data: {settings: {enabled: true, request_days: 3}, disk_bytes: 42})

    freeze_time do
      sync

      assert_equal "collecting", setting.state
      assert_equal Time.current.change(usec: 0), setting.heard_at
    end

    assert_equal 3, setting.options["request_days"]
    assert_equal 42, setting.report["disk_bytes"]
  end

  test "every refusal is a state with its own step" do
    {403 => "no_scope", 404 => "unsupported", 503 => "unreachable"}.each do |status, state|
      answer(status, status: "error", error: "nope")
      sync

      assert_equal state, setting.state, status.to_s
    end
  end

  test "a server that stops answering keeps its last report and the moment of it" do
    answer(200, status: "ok", data: {settings: {enabled: true}})
    travel_to(1.hour.ago) { sync }

    stub_request(:get, URL).to_timeout
    sync

    assert_equal "unreachable", setting.state
    assert setting.reported_settings["enabled"]
    assert setting.silent?
  end

  test "what the operator chose here wins over what the server reports" do
    TrafficSetting.create!(server: @server, payload: {"ip_hours" => 1})
    answer(200, status: "ok", data: {settings: {enabled: true, ip_hours: 24, request_days: 3}})
    sync

    assert_equal [1, 3], setting.options.values_at("ip_hours", "request_days")
  end
end
