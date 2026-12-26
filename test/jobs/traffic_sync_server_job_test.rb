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

  # The alerts are evaluated by the same three threads.
  test "a server that is down is not waited for as long as a change is" do
    TrafficSetting.create!(server: @server, payload: {"wanted" => {"ip_hours" => 1}})
    stub_request(:get, URL).to_timeout
    assert_equal [Voodu::Client::DEFAULT_TIMEOUT], waits { sync }

    answer(200, status: "ok", data: {settings: {enabled: true}})
    answer_put(200, status: "ok", data: {enabled: true, ip_hours: 1})
    assert_equal [Voodu::Client::DEFAULT_TIMEOUT, 30], waits { sync }
  end

  # The timeout of each client that the block opens.
  def waits
    seen = []
    Voodu::Client.define_singleton_method(:new) { |*args, **options|
      super(*args, **options).tap { |client| seen << client.instance_variable_get(:@timeout) }
    }
    yield
    seen
  ensure
    Voodu::Client.singleton_class.remove_method(:new)
  end

  test "what the operator chose here wins over what the server reports" do
    TrafficSetting.create!(server: @server, payload: {"wanted" => {"ip_hours" => 1}})
    answer(200, status: "ok", data: {settings: {enabled: true, ip_hours: 24, request_days: 3}})
    sync

    assert_equal [1, 3], setting.options.values_at("ip_hours", "request_days")
  end

  PUT_URL = %r{/api/pat/v1/traffic/settings\z}

  def answer_put(status, body) = stub_request(:put, PUT_URL).to_return(status: status, body: body.to_json, headers: {"content-type" => "application/json"})

  test "a change is sent once, over what the server has, and then it is done" do
    answer(200, status: "ok", data: {settings: {version: 4, enabled: true, request_days: 3}})
    put = answer_put(200, {status: "ok", data: {version: 5, enabled: true, request_days: 3, ip_hours: 1}})
      .with { |request| JSON.parse(request.body).values_at("version", "request_days", "ip_hours") == [5, 3, 1] }
    TrafficSetting.for_update(@server).change!("ip_hours" => 1)

    2.times { sync }

    assert_requested put, times: 1
    assert_empty setting.wanted
  end

  test "with nothing to change nothing is sent" do
    answer(200, status: "ok", data: {settings: {version: 4}})
    put = answer_put(200, {})

    sync

    assert_not_requested put
  end

  test "a refusal is kept with its reason and is not repeated every minute" do
    answer(200, status: "ok", data: {settings: {version: 4}})
    {409 => "older", 422 => "ip_hours must be", 502 => "router refused"}.each do |status, reason|
      put = answer_put(status, {status: "error", error: reason})
      TrafficSetting.for_update(@server).change!("ip_hours" => 1)
      WebMock.reset_executed_requests!

      2.times { sync }

      assert_requested put, times: 1
      assert_equal [reason, {"ip_hours" => 1}], [setting.push_error, setting.wanted]
      assert_equal "ok", setting.status["state"], "the server does answer"
    end
  end

  test "a server that is down gets the change when it is back" do
    TrafficSetting.for_update(@server).change!("enabled" => true)
    stub_request(:get, URL).to_timeout
    sync
    assert_equal({"enabled" => true}, setting.wanted)

    answer(200, status: "ok", data: {settings: {version: 0}})
    answer_put(200, {status: "ok", data: {version: 1, enabled: true}})
    sync

    assert_equal "collecting", setting.state
  end

  test "a refused change does not hold a deletion" do
    answer(200, status: "ok", data: {settings: {version: 4}})
    answer_put(422, {status: "error", error: "no"})
    forget = stub_request(:post, %r{/traffic/forget\z}).with(body: {ip: "203.0.113.7"}.to_json).to_return(status: 200, body: "{}")
    TrafficSetting.for_update(@server).change!("ip_hours" => 1)
    TrafficErasure.ask(@server, kind: "ip", ip: "203.0.113.7")

    sync

    assert_requested forget, times: 1
  end

  test "the rules of the WAF go in the same conversation, once" do
    answer(200, status: "ok", data: {settings: {version: 4}, waf: {version: 0}})
    put = stub_request(:put, %r{/traffic/waf\z})
      .with { |request| JSON.parse(request.body).values_at("version", "mode") == [1, "block"] }
      .to_return(status: 200, body: {status: "ok", data: {version: 1, mode: "block"}}.to_json, headers: {"content-type" => "application/json"})
    @server.org.update!(waf: {"mode" => "block"})

    sync
    answer(200, status: "ok", data: {settings: {version: 4}, waf: {version: 1}})
    sync

    assert_requested put, times: 1
    assert_equal "applied", WafSync.new(setting).state
  end
end
