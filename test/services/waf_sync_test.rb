# frozen_string_literal: true

require "test_helper"
require "waf_test_helper"

class WafSyncTest < ActiveSupport::TestCase
  include WafTestHelper

  fixtures :orgs, :servers

  NOW = Time.utc(2026, 12, 26, 12)

  # A controller: keeps the last document, refuses an older version.
  class FakeServer
    attr_accessor :error, :lose_answer, :off
    attr_reader :document, :puts

    def initialize = (@document = {"version" => 0, "rules" => []}) && (@puts = [])

    def put_waf(document, turn_on:)
      @puts << document
      raise Voodu::Client::ServerError, error if error
      raise Voodu::Client::Error, "stale" if document["version"] < @document["version"]

      @document = document
      @off = false if turn_on
      raise Voodu::Client::TransportError, "timeout" if lose_answer

      report
    end

    def report
      {"version" => @document["version"], "mode" => @document["mode"], "rules" => @document["rules"].size, "turned_off" => off == true}
    end
  end

  setup do
    @org = orgs(:acme)
    @alpha = servers(:alpha)
    @server = FakeServer.new
  end

  def mode(value) = @org.update!(waf: @org.waf.merge("mode" => value))

  # What the job does each minute: ask, then send.
  def tick(now: NOW, server: @alpha)
    TrafficSetting.for_update(server).answered!({"waf" => @server.report}, now: now)
    sync(now: now, server: server).run(@server)
  end

  def sync(now: NOW, server: @alpha) = WafSync.new(TrafficSetting.of(Server.find(server.id)), now: now)

  test "a console that never set anything sends nothing" do
    tick

    assert_empty @server.puts
    assert_equal "none", sync.state
  end

  test "the rules go once, and again only when something changed" do
    mode("block")
    rule = waf_rule(@org)
    assert_equal "sending", sync.state

    3.times { tick }
    assert_equal ["applied", 1, 1], [sync.state, @server.puts.size, @server.document["version"]]

    rule.update!(enabled: false)
    assert_equal "sending", sync.state
    2.times { tick }

    assert_equal [2, []], [@server.puts.size, @server.document["rules"]]
  end

  test "removing the last rule still reaches the server" do
    mode("block")
    rule = waf_rule(@org)
    tick
    rule.destroy!
    @org.update!(waf: {})

    tick

    assert_equal ["off", []], @server.document.values_at("mode", "rules")
  end

  test "a refusal is kept with its reason, waits, and new rules do not wait" do
    mode("block")
    waf_rule(@org)
    @server.error = "rule admin: bad"

    tick
    assert_equal ["failed", "rule admin: bad"], [sync.state, sync.error]

    tick(now: NOW + 1.minute)
    assert_equal 1, @server.puts.size, "too early"
    tick(now: NOW + 2.minutes)
    assert_equal 2, @server.puts.size
    tick(now: NOW + 5.minutes)
    assert_equal 2, @server.puts.size, "the second wait is longer"

    waf_rule(@org, name: "Another")
    @server.error = nil
    tick(now: NOW + 5.minutes)

    assert_equal "applied", sync.state
  end

  test "try again does not wait" do
    mode("block")
    @server.error = "down"
    tick
    @server.error = nil
    sync.retry!

    tick

    assert_equal "applied", sync.state
  end

  test "an answer that was lost is not another console" do
    mode("block")
    @server.lose_answer = true
    tick
    @server.lose_answer = false

    tick(now: NOW + 10.minutes)

    assert_equal ["applied", 2], [sync.state, @server.document["version"]]
  end

  test "rules written by another console are left alone until somebody decides" do
    mode("block")
    tick
    @server.put_waf({"version" => 9, "mode" => "record", "rules" => []}, turn_on: false)

    3.times { tick }
    assert_equal ["foreign", 9], [sync.state, @server.document["version"]]

    sync.retry!
    tick

    assert_equal ["applied", 10, "block"], [sync.state, *@server.document.values_at("version", "mode")]
  end

  test "a server installed again gets the rules back" do
    mode("block")
    waf_rule(@org)
    tick
    @server = FakeServer.new

    tick

    assert_equal 1, @server.document["rules"].size
  end

  test "turned off on the server stays off until a person turns it on" do
    mode("block")
    tick
    @server.off = true
    tick
    assert_equal "turned_off", sync.state

    waf_rule(@org)
    2.times { tick }
    assert_equal ["turned_off", 1], [sync.state, @server.document["rules"].size], "it still gets the rules"

    TrafficSetting.for_update(@alpha).turn_waf_on!
    2.times { tick }

    assert_equal ["applied", 3], [sync.state, @server.puts.size]
  end

  test "a rule the server left out comes with the reason" do
    TrafficSetting.for_update(@alpha).answered!({"router" => {"inactive_rules" => [{"id" => "r1", "reason" => "no country database"}]}})

    assert_equal({"r1" => "no country database"}, sync.inactive)
  end
end
