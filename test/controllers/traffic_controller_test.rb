# frozen_string_literal: true

require "test_helper"
require "traffic_test_helper"

class TrafficControllerTest < ActionDispatch::IntegrationTest
  include TrafficTestHelper

  fixtures :all

  BLOCKS = Components::Traffic::Block::NAMES

  setup do
    clear_traffic
    @server = servers(:alpha)
    @key = @server.key
    record_traffic(@server, traffic_line("a", at: 1.hour.ago, path: "/checkout", ip: "198.51.100.9"))
  end

  teardown { clear_traffic }

  def block(name, **params)
    get traffic_block_path(server_key: @key, block: name, params: params), headers: {"Turbo-Frame" => "traffic-#{name}"}

    assert_response :success, name
    response.body
  end

  test "the page is a shell with one lazy frame per block" do
    get traffic_path(server_key: @key, country: "BR")

    assert_response :success
    BLOCKS.each do |name|
      assert_select "turbo-frame#traffic-#{name}[loading=lazy][src=?]", traffic_block_path(server_key: @key, block: name, country: "BR")
    end
  end

  # The reason the page opens at once whatever the size of the week behind it.
  test "the shell runs no query that grows with the requests" do
    queries = []
    counter = ->(event) { queries << event.payload[:sql] if event.payload[:sql].match?(/FROM "?traffic_(requests|daily|hourly)/) }

    ActiveSupport::Notifications.subscribed(counter, "sql.active_record") { get traffic_path(server_key: @key) }

    assert queries.all? { |sql| sql.match?(/LIMIT/) }, queries.inspect
    assert_operator queries.size, :<=, 1
  end

  test "each block answers its own frame and nothing else" do
    BLOCKS.each do |name|
      html = Nokogiri::HTML5.fragment(block(name))

      assert_equal ["traffic-#{name}"], html.css("turbo-frame").map { |frame| frame["id"] }, name
      assert_empty html.css("main, html"), name
    end
  end

  test "a filter reaches every block" do
    record_traffic(@server, traffic_line("b", at: 1.hour.ago, country: "US", path: "/other"))

    assert_match "/checkout", block("path", country: "BR")
    assert_no_match "/other", block("path", country: "BR")
  end

  # `host` is also an option of url_for: passed as a keyword it disappears, and
  # the blocks answer for every site under a filter that says one.
  test "no filter is lost on the way to a block, to a link or back to the page" do
    filters = {
      host: "a.example.com", country: "BR", response: "5xx", path: "/x", ip: "198.51.100.9",
      browser: "curl", os: "Linux", device: "bot"
    }

    assert_equal TrafficPageData::FILTER_LABELS.keys.sort, filters.keys.sort

    query_of = ->(url) { Rack::Utils.parse_query(URI(url).query).symbolize_keys }

    get traffic_path(server_key: @key, params: filters)
    page = Nokogiri::HTML5(response.body)

    BLOCKS.each { |name| assert_equal filters, query_of.call(page.at_css("#traffic-#{name}")["src"]), name }
    assert_equal filters.except(:path), query_of.call(page.at_css("a[aria-label^='Remove filter Path']")["href"])

    get traffic_block_path(server_key: @key, block: "hosts", params: filters)
    assert_equal filters, query_of.call(response.location)
  end

  test "the numbers of one host are the numbers of that host" do
    record_traffic(@server, traffic_line("b", at: 1.hour.ago, host: "api.example.com", path: "/only-api"))

    get traffic_path(server_key: @key, params: {host: "api.example.com"})
    source = Nokogiri::HTML5(response.body).at_css("#traffic-path")["src"]
    get source, headers: {"Turbo-Frame" => "traffic-path"}

    assert_match "/only-api", response.body
    assert_no_match "/checkout", response.body
  end

  test "a filter click replaces only the shell" do
    get traffic_path(server_key: @key, country: "BR"), headers: {"Turbo-Frame" => "traffic"}

    assert_select "turbo-frame#traffic", 1
    assert_select "main", 0
  end

  # "Nothing here" and "your filter hides it" need different next steps.
  test "every block without data says why, and only a filter offers a way out" do
    BLOCKS.excluding("notices", "filters", "kpis").each do |name|
      with_filter = Nokogiri::HTML5.fragment(block(name, host: "nobody.example.com", country: "JP"))

      # A list keeps its own values when the page is filtered by it.
      next if name == "hosts" || name == "places"

      assert_match "No requests match these filters", with_filter.text, name
      assert_equal traffic_path(server_key: @key), with_filter.css("a").find { |a| a.text == "Clear filters" }["href"], name
    end

    record_traffic(servers(:gamma), traffic_line("g", at: 1.hour.ago))
    TrafficRequest.where(server_id: @server.id).delete_all

    BLOCKS.excluding("notices", "filters", "kpis").each do |name|
      text = Nokogiri::HTML5.fragment(block(name)).text

      assert_match "No requests in the last 24 hours", text, name
      assert_no_match "Clear filters", text, name
    end
  end

  test "no request at all has no rate, and no flat line pretending to be data" do
    html = Nokogiri::HTML5.fragment(block("kpis", host: "nobody.example.com"))

    assert_equal ["0", "0", "0 B", "–", "–"], html.css("[aria-label]").map(&:text)
    assert_empty html.css("svg")
  end

  test "each bar can be read out" do
    readouts = Nokogiri::HTML5.fragment(block("responses")).css("[data-readout]").map { |bar| bar["data-readout"] }

    assert_equal 24, readouts.size
    assert_equal 1, readouts.count { |text| text.include?("· 1 request") }
  end

  test "one block that fails says so in its own frame" do
    broken = TrafficPageData.new([@server], {})
    broken.define_singleton_method(:hosts) { raise ActiveRecord::StatementInvalid, "database is locked" }

    TrafficPageData.stub(:new, broken) { assert_match "could not load", block("hosts") }
    assert_match "/checkout", block("path")
  end

  test "a block opened as a page goes to the whole screen" do
    get traffic_block_path(server_key: @key, block: "hosts", country: "BR")

    assert_redirected_to traffic_path(server_key: @key, country: "BR")
  end

  test "an owner sees addresses" do
    assert_match "198.51.100.9", block("ip")
  end

  test "a member sees no address, in no block, by no parameter" do
    sign_in_as(email: users(:contractor).email)
    get traffic_path(server_key: @key)

    assert_response :success
    assert_select "turbo-frame#traffic-ip", 0

    BLOCKS.each do |name|
      assert_no_match "198.51.100.9", block(name).gsub("ip=198.51.100.9", ""), name
      assert_no_match "198.51.100.9", block(name, ip: "198.51.100.9"), name
    end
  end

  test "a member sees only the servers they were given" do
    record_traffic(servers(:beta), traffic_line("b", at: 1.hour.ago, path: "/secret"))
    assert_match "/secret", block("path")

    sign_in_as(email: users(:contractor).email)
    assert_no_match "/secret", block("path")
  end

  test "the traffic of another org never shows" do
    record_traffic(servers(:gamma), traffic_line("g", at: 1.hour.ago, path: "/globex"))

    assert_no_match "/globex", block("path")
  end

  test "the free plan gets 24 hours, from the query and not only from the button" do
    record_traffic(@server, traffic_line("old", at: 3.days.ago, path: "/old"))
    assert_match "/old", block("path", range: "7d")

    unlicensed do
      assert_no_match "/old", block("path", range: "7d")
      get traffic_path(server_key: @key)
      assert_select "[aria-disabled=true]", 2
    end
  end

  test "before the first request the page explains, asks for no block and keeps looking" do
    clear_traffic
    TrafficSetting.create!(server: @server).answered!({"settings" => {"enabled" => false}})

    get traffic_path(server_key: @key)

    assert_select "turbo-frame#traffic[src]", 1
    assert_select "turbo-frame#traffic turbo-frame", 0
    assert_match "vd traffic enable", response.body
    assert_match "No traffic recorded yet", response.body
  end

  test "a path that is markup is shown as text" do
    record_traffic(@server, traffic_line("x", at: 1.hour.ago, path: "/<script>alert(1)</script>"))

    assert_no_match "<script>alert(1)", block("path")
  end

  test "the address in a filter stays out of the request log" do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)

    assert_equal({"ip" => "[FILTERED]", "script" => "a", "zip" => "b"}, filter.filter({"ip" => "1.2.3.4", "script" => "a", "zip" => "b"}))
  end

  private

  def unlicensed
    licensed = Rails.application.config.x.license
    Rails.application.config.x.license = LicenseToken.new(status: :none, claims: {})
    yield
  ensure
    Rails.application.config.x.license = licensed
  end
end
