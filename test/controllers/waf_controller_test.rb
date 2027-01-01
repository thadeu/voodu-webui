# frozen_string_literal: true

require "test_helper"
require "traffic_test_helper"
require "waf_test_helper"

class WafControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include TrafficTestHelper
  include WafTestHelper

  fixtures :all

  setup do
    clear_traffic
    @org = orgs(:acme)
    @alpha = servers(:alpha)
    @key = @alpha.key
  end

  teardown { clear_traffic }

  def block(name, **params)
    params, name = {tab: name}, "rules" if name == "protections"

    get waf_block_path(server_key: @key, block: name, params: params), headers: {"Turbo-Frame" => "waf-#{name}"}

    assert_response :success
    Nokogiri::HTML5.fragment(response.body)
  end

  def rule_fields(**changes)
    {
      name: "Admin", action_name: "block", ends: "never", save: "trial",
      when: {"0" => {field: "path", op: "starts_with", text: "/admin"}}
    }.merge(changes)
  end

  def create(**changes) = post(waf_rules_path(server_key: @key), params: rule_fields(**changes))

  test "the page opens empty, with a frame for each block" do
    get waf_path(server_key: @key)

    assert_response :success
    %w[stats rules latest].each { |name| assert_select "turbo-frame#waf-#{name}[loading=lazy]" }
    assert_match "No rules yet", block("rules").text
    assert_match "No request matched a rule", block("latest").text
  end

  test "the first rule starts the WAF, records only, and goes to every server" do
    assert_enqueued_jobs(@org.servers.count, only: TrafficSyncServerJob) { create }

    @org.reload
    assert_redirected_to waf_path(server_key: @key)
    assert_equal ["block", ["www.example.com"]], @org.waf.values_at("mode", "hosts")
    assert_equal ["block", "record"], [@org.waf_rules.first.action, @org.waf_rules.first.effective_action]
  end

  test "blocking right away is the other button" do
    create(save: "now")

    assert_equal "block", @org.waf_rules.first.effective_action
  end

  test "a new rule does not undo an Off that somebody chose" do
    patch waf_path(server_key: @key), params: {mode: "off"}
    create

    assert_equal "off", @org.reload.waf["mode"]
  end

  test "a wrong rule comes back with the reason and is not saved" do
    create(when: {"0" => {field: "ip", op: "is", text: "10.0.0.999"}})

    assert_response :unprocessable_entity
    assert_match "is not an IP address", response.body
    assert_select "input[name='when[0][text]'][value='10.0.0.999']"
    assert_equal 0, @org.waf_rules.count
  end

  test "the test answers in its frame and saves nothing" do
    record_traffic(@alpha, traffic_line("a", at: 1.hour.ago, path: "/admin/x"), traffic_line("b", at: 1.hour.ago))

    post test_waf_rules_path(server_key: @key), params: rule_fields

    assert_select "turbo-frame#waf-test", text: /1of 2 requests match/
    assert_equal 0, WafRule.count
  end

  test "one rule for a domain, everywhere the host can be written" do
    hosts = %w[eime.test api.eime.test api.sandbox.eime.test other.test]
    record_traffic(@alpha, *hosts.map { |host| traffic_line(host, at: 1.hour.ago, host: host, country: "NL") })
    abroad = {field: "country", op: "is_not", picks: %w[BR]}

    [
      {hosts: ["*.eime.test"], when: {"0" => abroad}},
      {when: {"0" => abroad, "1" => {field: "host", op: "is", text: "*.eime.test"}}}
    ].each do |fields|
      post test_waf_rules_path(server_key: @key), params: rule_fields(**fields)

      assert_select "turbo-frame#waf-test", text: /3of 4 requests match/
    end

    get new_waf_rule_path(server_key: @key)
    assert_select "input[type=checkbox][name='hosts[]']" do |boxes|
      assert_equal ["*.eime.test", *hosts.sort], boxes.map { |box| box["value"] }
    end
  end

  test "a half-typed rule tests as a hint" do
    post test_waf_rules_path(server_key: @key), params: rule_fields(when: {"0" => {field: "path", op: "is", text: "admin"}})

    assert_response :success
    assert_match "must start with /", response.body
  end

  test "a switch turns a rule off and answers with its block" do
    rule = waf_rule(@org)

    patch toggle_waf_rule_path(server_key: @key, id: rule.id), headers: {"Turbo-Frame" => "waf-rules"}

    assert_redirected_to waf_block_path(server_key: @key, block: "rules")
    assert_not rule.reload.enabled?
  end

  test "a protection goes from off to recording to blocking" do
    patch waf_protection_path(server_key: @key, key: "scanner_paths"), params: {enabled: "1"}
    rule = @org.waf_rules.first
    assert_equal "record", rule.effective_action
    assert_match "Start blocking", block("protections").text

    patch enforce_waf_rule_path(server_key: @key, id: rule.id)

    assert_equal "block", rule.reload.effective_action
    assert_no_match "Start blocking", block("protections").text

    patch waf_protection_path(server_key: @key, key: "nothing"), params: {enabled: "1"}
    assert_response :not_found
  end

  test "the sign-in guard is set up in the form of a rule, once" do
    assert_equal ["Set up Sign-in guard", "Set up Only through Cloudflare"], block("protections").css("a[aria-label]").map { |link| link["aria-label"] }

    get new_waf_rule_path(server_key: @key, params: {protection: "sign_in_guard"})
    assert_select "input[name=protection][value=sign_in_guard]"
    assert_select "input[name=limit_requests][value='10']"

    create(protection: "sign_in_guard", action_name: "slow_down", limit_requests: "5", limit_window: "60")
    rule = @org.waf_rules.first
    assert_equal ["sign_in_guard", 5, true], [rule.protection, rule.limit["requests"], rule.trial?]
    assert_match "more than 5 per minute from one IP", block("protections").text
    assert_match "No rules yet", block("rules").text

    get new_waf_rule_path(server_key: @key, params: {protection: "sign_in_guard"})
    assert_redirected_to edit_waf_rule_path(server_key: @key, id: rule.id)
  end

  test "Only through Cloudflare refuses to block without proof, even when asked to save and block" do
    post waf_rules_path(server_key: @key), params: {protection: "only_cloudflare", save: "now"}
    assert_response :unprocessable_entity
    assert_match "pick the ones that are behind Cloudflare", response.body

    post waf_rules_path(server_key: @key), params: {protection: "only_cloudflare", hosts: ["", "shop.test"], save: "now"}
    rule = @org.waf_rules.first
    assert_equal [["shop.test"], true], [rule.hosts, rule.trial?]

    patch enforce_waf_rule_path(server_key: @key, id: rule.id)
    assert_match "shop.test had no request", flash[:alert]
    assert_predicate rule.reload, :trial?
  end

  test "the rules and the protections are two tabs of one card, and the address says which" do
    create

    card = block("rules")
    assert_equal ["Your rules", "Ready-made protections"], card.css("nav[aria-label=Rules] a").map(&:text)
    assert_equal ["Your rules"], card.css("nav a[aria-current]").map(&:text)
    assert_no_match "Scanner paths", card.text

    card = block("protections")
    assert_equal ["Ready-made protections"], card.css("nav a[aria-current]").map(&:text)
    assert_match "Scanner paths", card.text

    get waf_path(server_key: @key, params: {tab: "protections", log_query: "state:on"})
    assert_select "turbo-frame#waf-rules" do |frames|
      assert_equal({"tab" => "protections", "log_query" => "state:on"}, Rack::Utils.parse_query(URI(frames.first["src"]).query))
    end
  end

  test "the rules are filtered, sorted and paged, and a switch comes back to the same place" do
    12.times { |index| waf_rule(@org, name: format("Rule %02d", index + 1), action: index.even? ? "block" : "record") }
    rows = ->(card) { card.css("tbody th").map { |cell| cell.text.delete_suffix("Edit") } }

    assert_equal 10, rows.call(block("rules")).size
    assert_equal ["Rule 11", "Rule 12"], rows.call(block("rules", page: "2"))
    assert_equal "Rule 12", rows.call(block("rules", sort: "-name")).first

    found = block("rules", log_query: "action:record name:*1*")
    assert_equal ["Rule 10", "Rule 12"], rows.call(found)
    assert_empty found.css("button[aria-label^=Move]"), "the neighbours on the screen are not the real ones"
    assert_match "To move a rule", found.text

    form = block("rules", page: "2").css("tbody form[action*=toggle]").first
    patch form["action"], headers: {"Turbo-Frame" => "waf-rules"}
    assert_redirected_to waf_block_path(server_key: @key, block: "rules", params: {page: 2})

    wrong = block("rules", log_query: "colour:red")
    assert_match "is not a filter of this list", wrong.text
    assert_empty rows.call(wrong)
  end

  test "the filter says what a field can be" do
    create

    get waf_rule_values_path(server_key: @key, params: {field: "state", log_value: ""})
    assert_equal [["on", 1], ["off", 0], ["trial", 1], ["ended", 0]], response.parsed_body.map { |choice| choice.values_at("value", "count") }

    get waf_rule_values_path(server_key: @key, params: {field: "payload"})
    assert_empty response.parsed_body
  end

  test "the order can be changed, and stops at the ends" do
    a, b = %w[a b].map { |name| waf_rule(@org, name: name) }
    names = -> { @org.waf_rules.reload.map(&:name) }

    patch move_waf_rule_path(server_key: @key, id: b.id), params: {to: "up"}
    assert_equal %w[b a], names.call

    patch move_waf_rule_path(server_key: @key, id: a.id), params: {to: "down"}
    assert_equal %w[b a], names.call
  end

  test "saved here is never shown as running there" do
    create
    setting = TrafficSetting.for_update(@alpha)
    status = -> {
      get waf_status_path(server_key: @key)
      Nokogiri::HTML5.fragment(response.body).text
    }

    setting.answered!({"waf" => {"version" => 0}})
    assert_match(/alpha.*Sending the rules/m, status.call)

    setting.waf_note!({"error" => "rule x: bad", "failed" => WafDocument.new(Server.find(@alpha.id)).digest})
    assert_match(/Refused: rule x: bad.*Try again/m, status.call)
    assert_no_match "Applied on", status.call

    post retry_waf_path(server_key: @key), params: {server: @alpha.key}
    assert_nil setting.reload.status["waf"]["error"]
  end

  test "turned off on the server says so, and a person can undo it" do
    create
    setting = TrafficSetting.for_update(@alpha)
    setting.answered!({"waf" => {"version" => 1, "turned_off" => true}})
    setting.waf_note!({"sent" => {"version" => 1, "digest" => WafDocument.new(Server.find(@alpha.id)).digest}, "tried" => 1})

    get waf_status_path(server_key: @key)
    assert_match "Turned off on the server", response.body

    post turn_on_waf_path(server_key: @key), params: {server: @alpha.key}
    assert setting.reload.payload["waf_turn_on"]
  end

  test "Analytics offers a rule about what is filtered, when a rule can say it" do
    record_traffic(@alpha, traffic_line("a", at: 1.hour.ago))

    get traffic_path(server_key: @key, params: {country: "NL", host: "shop.example.com"})
    href = css_select("a").find { |link| link.text == "Create WAF rule" }["href"]
    get href
    assert_select "input[value=NL][checked]"

    [{response: "4xx"}, {browser: "Chrome"}, {}].each do |filters|
      get traffic_path(server_key: @key, params: filters)
      assert_no_match "Create WAF rule", response.body
    end
  end

  test "a rule of another org does not exist here" do
    rule = waf_rule(orgs(:globex))

    [[:get, edit_waf_rule_path(server_key: @key, id: rule.id)], [:delete, waf_rule_path(server_key: @key, id: rule.id)],
      [:patch, enforce_waf_rule_path(server_key: @key, id: rule.id)]].each { |verb, path| public_send(verb, path) }

    assert WafRule.exists?(rule.id)
  end

  test "a country is picked from our own list, with the ones in use on top" do
    rule = waf_rule(@org, when: [{"field" => "country", "op" => "is_not", "values" => %w[PT BR]}])
    get edit_waf_rule_path(server_key: @key, id: rule.id)

    picker = "[data-waf-rule-target=slot] [data-picker=country]"
    assert_equal %w[BR PT], css_select("#{picker} input[checked]").map { |input| input["value"] }
    assert_equal %w[BR PT], css_select("#{picker} input[type=checkbox]").first(2).map { |input| input["value"] }
    assert_select "#{picker} input[data-dropdown-target=filter]", 1
    assert_select "#{picker} [data-ds-multiselect-target=label]", text: "Brazil, Portugal"
    assert_select "datalist", 0

    patch waf_rule_path(server_key: @key, id: rule.id), params: rule_fields(when: {"0" => {field: "country", op: "is", picks: %w[CN]}})
    assert_equal [%w[CN]], WafRule.find(rule.id).conditions.map(&:values)

    create(when: {"0" => {field: "country", op: "is"}})
    assert_response :unprocessable_entity
  end

  test "a rule has one main button to save it, and Delete is not beside it" do
    shown = -> { css_select("form[data-controller~=dirty-form] button[name=save]:not([hidden])").map { |button| button.text.strip } }

    get edit_waf_rule_path(server_key: @key, id: waf_rule(@org, action: "record").id)
    assert_equal ["Save"], shown.call

    get edit_waf_rule_path(server_key: @key, id: waf_rule(@org, name: "Admin", action: "block").id)
    assert_equal ["Save and record only", "Save and block now"], shown.call, "Enter presses the first one"

    assert_select "form[data-discards-changes] button", text: "Delete rule"
  end

  test "a member reads the rules and changes none" do
    rule = waf_rule(@org, name: "Admin", trial: true)
    sign_in_as(email: users(:contractor).email)

    get waf_path(server_key: @key)
    assert_response :success
    assert_no_match "New rule", response.body
    assert_select "button[name=mode]", false

    list = block("rules")
    assert_match "Admin", list.text
    assert_empty list.css("form[method=post], a[href*=edit]")

    create
    patch waf_path(server_key: @key), params: {mode: "off"}
    patch waf_protection_path(server_key: @key, key: "attack_tools"), params: {enabled: "1"}
    patch toggle_waf_rule_path(server_key: @key, id: rule.id)
    patch enforce_waf_rule_path(server_key: @key, id: rule.id)
    delete waf_rule_path(server_key: @key, id: rule.id)
    post test_waf_rules_path(server_key: @key), params: rule_fields
    get new_waf_rule_path(server_key: @key)
    assert_response :redirect

    assert_equal [[rule.id], true, true, {}], [@org.waf_rules.reload.ids, rule.reload.enabled?, rule.trial?, @org.reload.waf]
  end
end
