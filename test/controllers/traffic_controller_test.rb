# frozen_string_literal: true

require "test_helper"
require "traffic_test_helper"
require "waf_test_helper"

class TrafficControllerTest < ActionDispatch::IntegrationTest
  include TrafficTestHelper
  include WafTestHelper

  fixtures :all

  BLOCKS = Components::Traffic::Block::NAMES

  setup do
    clear_traffic
    @server = servers(:alpha)
    @key = @server.key
    record_traffic(@server, traffic_line("a", at: 10.minutes.ago, path: "/checkout", ip: "198.51.100.9"))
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

  test "the time and the interval reach every block, and every link keeps them" do
    dates = {range: "custom", from: 3.hours.ago.utc.iso8601, until: 1.hour.ago.utc.iso8601, interval: "5m"}

    get traffic_path(server_key: @key, params: {**dates, country: "BR"})
    page = Nokogiri::HTML5(response.body)
    query_of = ->(url) { Rack::Utils.parse_query(URI(url).query).symbolize_keys }

    BLOCKS.each { |name| assert_equal({**dates, country: "BR"}, query_of.call(page.at_css("#traffic-#{name}")["src"]), name) }

    clear = page.css("a").find { |link| link.text == "Clear filters" }
    assert_equal dates, query_of.call(clear["href"])

    form = page.at_css("form[data-controller='time-range-filter']")
    assert_equal ["traffic", "5m", "BR"], [form["data-turbo-frame"], *%w[interval country].map { |name| form.at_css("[name=#{name}]")["value"] }]
  end

  test "a filter reaches every block" do
    record_traffic(@server, traffic_line("b", at: 10.minutes.ago, country: "US", path: "/other"))

    assert_match "/checkout", block("path", country: "BR")
    assert_no_match "/other", block("path", country: "BR")
  end

  # `host` is also an option of url_for: passed as a keyword it disappears, and
  # the blocks answer for every site under a filter that says one.
  test "no filter is lost on the way to a block, to a link or back to the page" do
    filters = {
      host: "a.example.com", country: "BR", response: "5xx", path: "/x", ip: "198.51.100.9",
      browser: "curl", os: "Linux", device: "bot", waf: "block"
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
    record_traffic(@server, traffic_line("b", at: 10.minutes.ago, host: "api.example.com", path: "/only-api"))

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

    record_traffic(servers(:gamma), traffic_line("g", at: 10.minutes.ago))
    TrafficRequest.where(server_id: @server.id).delete_all

    BLOCKS.excluding("notices", "filters", "kpis").each do |name|
      text = Nokogiri::HTML5.fragment(block(name)).text

      assert_match "No requests in the last hour", text, name
      assert_no_match "Clear filters", text, name
    end
  end

  test "no request at all has no rate, and no flat line pretending to be data" do
    html = Nokogiri::HTML5.fragment(block("kpis", host: "nobody.example.com"))

    assert_equal ["0", "0", "0 B", "–", "–"], html.css("[aria-label]").map(&:text)
    assert_empty html.css("svg")
  end

  test "each bar can be read out" do
    record_traffic(@server, traffic_line("b", at: 10.minutes.ago, status: 500), traffic_line("c", at: 10.minutes.ago), traffic_line("d", at: 10.minutes.ago))

    html = Nokogiri::HTML5.fragment(block("responses"))
    readings = html.css("[data-reading]").map { |bar| JSON.parse(bar["data-reading"]) }
    busy = readings.reject { |reading| reading["parts"].empty? }

    assert_equal 60, readings.size
    assert_equal [["4 requests", {"2xx" => ["3", "75.0%"], "5xx" => ["1", "25.0%"]}]], busy.map { |reading| reading.values_at("total", "parts") }
    assert_equal TrafficPageData::RESPONSES.keys.reverse, html.css("[data-family]").map { |row| row["data-family"] }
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

  test "the requests say what the firewall did and which rule it was" do
    rule = waf_rule(@server.org, name: "No scanners")
    record_traffic(@server, traffic_line("b", at: 1.minute.ago, path: "/.env", status: 403, waf: "block", waf_rule: rule.id))
    rows = ->(html) { Nokogiri::HTML5.fragment(html).css("tbody tr").map { |row| row.text.squish } }

    all = rows.call(block("waf_logs"))

    assert_match(/Blocked.*No scanners.*GET \/\.env.*403/, all.first)
    assert_match(/Passed.*–.*\/checkout/, all.last)
    assert_equal 1, rows.call(block("waf_logs", waf: "block")).size
  end

  test "order, pages and search stay in the frame of the table and keep the filters" do
    11.times { |index| record_traffic(@server, traffic_line("m#{index}", at: 1.minute.ago)) }
    html = Nokogiri::HTML5.fragment(block("waf_logs", country: "BR", log_query: "status:200", sort: "path"))
    links = html.css("th a, nav a")

    assert_equal ["traffic-waf_logs"], links.map { |link| link["data-turbo-frame"] }.uniq
    assert_equal 10, html.css("tbody tr").size
    assert_equal "ascending", html.at_css("th[aria-sort]")["aria-sort"]

    links.each do |link|
      query = Rack::Utils.parse_query(URI(link["href"]).query)

      assert_equal ["BR", "status:200"], query.values_at("country", "log_query"), link.text
    end

    get html.at_css("nav a[aria-label=Next]")["href"], headers: {"Turbo-Frame" => "traffic-waf_logs"}
    assert_equal 2, Nokogiri::HTML5.fragment(response.body).css("tbody tr").size
  end

  test "the address of the page gives the table its state back" do
    state = {log_query: "status:>=400", sort: "-ms", rows: 25}

    get traffic_path(server_key: @key, params: state)
    page = Nokogiri::HTML5(response.body)

    assert_equal traffic_block_path(server_key: @key, block: "waf_logs", params: state), page.at_css("#traffic-waf_logs")["src"]
    assert_equal traffic_block_path(server_key: @key, block: "kpis"), page.at_css("#traffic-kpis")["src"]

    get traffic_block_path(server_key: @key, block: "waf_logs", params: state)
    assert_redirected_to traffic_path(server_key: @key, params: state)
  end

  test "each tag has a link that takes only it away" do
    html = Nokogiri::HTML5.fragment(block("waf_logs", country: "BR", log_query: "status:>=200 path:/checkout*"))
    remove = html.css("a[aria-label^=Remove]")

    assert_equal ["Remove Status at least 200", "Remove Path starts with /checkout"], remove.map { |link| link["aria-label"] }
    assert_equal traffic_block_path(server_key: @key, block: "waf_logs", params: {country: "BR", log_query: "path:/checkout*"}), remove.first["href"]
  end

  # With a second text box in the form, a browser ignores Enter.
  test "the filter bar is alone in its form" do
    form = Nokogiri::HTML5.fragment(block("waf_logs")).at_css("form[role=search]")

    assert_equal 1, form.css("input:not([type=hidden])").size
    assert_equal 1, form.css("button[type=submit]").size
  end

  test "the values for the menu follow the page, and addresses are for who may read them" do
    values = lambda do |**params|
      get traffic_log_values_path(server_key: @key, params: params)

      response.parsed_body.map { |option| option["value"] }
    end

    assert_equal ["/checkout"], values.call(field: "path")
    assert_empty values.call(field: "path", country: "US")
    assert_equal ["198.51.100.9"], values.call(field: "ip")

    sign_in_as(email: users(:contractor).email)
    assert_empty values.call(field: "ip")
  end

  test "a search that cannot be read says why and shows nothing" do
    html = Nokogiri::HTML5.fragment(block("waf_logs", log_query: "colour:red"))

    assert_match 'There is no field "colour"', html.at_css("[role=alert]").text
    assert_empty html.css("tbody tr")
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

    %w[ip:198.51.100.9 198.51.100.9].each do |search|
      assert_empty Nokogiri::HTML5.fragment(block("waf_logs", log_query: search)).css("tbody tr"), "a guess is not confirmed"
    end
  end

  test "a member sees only the servers they were given" do
    record_traffic(servers(:beta), traffic_line("b", at: 10.minutes.ago, path: "/secret"))
    assert_match "/secret", block("path")

    sign_in_as(email: users(:contractor).email)
    assert_no_match "/secret", block("path")
  end

  test "the traffic of another org never shows" do
    record_traffic(servers(:gamma), traffic_line("g", at: 10.minutes.ago, path: "/globex"))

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
    record_traffic(@server, traffic_line("x", at: 10.minutes.ago, path: "/<script>alert(1)</script>"))

    assert_no_match "<script>alert(1)", block("path")
  end

  test "the address in a filter stays out of the request log" do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)

    assert_equal({"ip" => "[FILTERED]", "log_query" => "[FILTERED]", "script" => "a", "zip" => "b"}, filter.filter({"ip" => "1.2.3.4", "log_query" => "ip:1.2.3.4", "script" => "a", "zip" => "b"}))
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
