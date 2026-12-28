# frozen_string_literal: true

require "test_helper"
require "traffic_test_helper"

class TrafficSettingsControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include TrafficTestHelper

  fixtures :all

  setup do
    clear_traffic
    @alpha = servers(:alpha)
    @beta = servers(:beta)
    @key = @alpha.key
  end

  teardown { clear_traffic }

  # Submits the form as the browser would: every field drawn, with some changed.
  def save(server: nil, **changes)
    get traffic_settings_path(server_key: @key, params: {server: server&.key}.compact)
    html = Nokogiri::HTML5(response.body)

    fields = html.css("[name^='settings[']").each_with_object({}) do |input, all|
      next if input["type"] == "checkbox" && !input.key?("checked")

      all[input["name"][/\[(.+)\]/, 1]] = (input.name == "textarea") ? input.text : input["value"].to_s
    end
    was = html.css("[name^='was[']").to_h { |input| [input["name"][/\[(.+)\]/, 1], input["value"].to_s] }

    patch traffic_settings_path(server_key: @key),
      params: {settings: fields.merge(changes.stringify_keys), was: was, server: server&.key}.compact
  end

  def wanted(server) = TrafficSetting.of(server).wanted

  test "the alert switches are rules of this console, and nothing is sent" do
    assert_no_enqueued_jobs(only: TrafficSyncServerJob) { save(alert_waf: "1") }

    assert_equal "Alerts saved.", flash[:notice]
    assert_equal [@alpha, servers(:beta)].map(&:id).sort, AlertRule.where(metric_kind: "waf_blocked").pluck(:server_id).sort & [@alpha.id, servers(:beta).id]
    assert_empty wanted(@alpha)

    save(server: @alpha, alert_waf: "0")
    get traffic_settings_path(server_key: @key)
    assert_select "input[name='was[alert_waf]'][value='']", 1, "one on and one off is Mixed"
  end

  test "a switch is Mixed only when the servers differ, on or off" do
    shown = -> {
      get traffic_settings_path(server_key: @key)
      Nokogiri::HTML5(response.body).at_css("[name='was[https_redirect]']")["value"]
    }
    change = ->(server, on) { TrafficSetting.for_update(server).change!("https_redirect" => on) }

    assert_equal "0", shown.call, "off on every server"

    change.call(@beta, true)
    assert_equal "", shown.call

    all_org_servers.each { |server| change.call(server, true) }
    assert_equal "1", shown.call
  end

  test "a save keeps the change and sends it to each server" do
    assert_enqueued_jobs(all_org_servers.size, only: TrafficSyncServerJob) { save(ip_hours: "1") }

    assert_redirected_to traffic_settings_path(server_key: @key)
    all_org_servers.each { |server| assert_equal({"ip_hours" => 1}, wanted(server)) }
  end

  test "submitting the page as it was drawn changes nothing" do
    TrafficSetting.for_update(@alpha).answered!({"settings" => {"enabled" => true, "ignore_ips" => ["10.0.0.1", "10.0.0.2"], "ip_hours" => 48}})

    assert_no_enqueued_jobs(only: TrafficSyncServerJob) { save }

    assert_empty wanted(@alpha)
    assert_equal "Nothing changed.", flash[:notice]
  end

  test "the form asks before somebody leaves with changes, also after a refusal" do
    changed = -> { Nokogiri::HTML5(response.body).at_css("form[data-controller='dirty-form']")["data-dirty-form-changed-value"] }

    get traffic_settings_path(server_key: @key)

    assert_equal "false", changed.call
    assert_select "form[data-controller='dirty-form'] template[data-dirty-form-target='template']", 1
    assert_match "Leave without saving", response.body

    save(ignore_ips: "office")

    assert_equal "true", changed.call
  end

  test "one server is changed alone, and the page stays on it" do
    save(server: @beta, enabled: "1")

    assert_equal [{}, {"enabled" => true}], [wanted(@alpha), wanted(@beta)]
    assert_redirected_to traffic_settings_path(server_key: @key, params: {server: @beta.key})
  end

  test "a wrong value comes back in the form with the reason" do
    save(ignore_ips: "office")

    assert_response :unprocessable_entity
    assert_select "textarea[name='settings[ignore_ips]']", text: "office"
    assert_match "is not an IP address", response.body
    assert_empty wanted(@alpha)
  end

  test "the state of each server says what to do" do
    applied = TrafficSetting.for_update(@alpha)
    applied.answered!({"settings" => {"enabled" => true}})
    refused = TrafficSetting.for_update(@beta)
    refused.answered!({"settings" => {"enabled" => true}})
    refused.change!("https_redirect" => true)
    assert_match "Sending your changes", status_of(@beta)

    refused.refused!("the router refused it")

    assert_match "Up to date. Collecting.", status_of(@alpha)
    assert_match(/Refused: the router refused it.*Try again/m, status_of(@beta))
  end

  test "try again sends a refused change now" do
    setting = TrafficSetting.for_update(@beta)
    setting.change!("enabled" => true)
    setting.refused!("no")

    assert_enqueued_with(job: TrafficSyncServerJob, args: [@beta.id]) do
      post retry_traffic_settings_path(server_key: @key), params: {server: @beta.key}
    end

    assert setting.reload.push_due?
  end

  test "deleting one address takes it from every server here and asks each one" do
    record_traffic(@alpha, traffic_line("a", at: 1.hour.ago))
    record_traffic(@beta, traffic_line("b", at: 1.hour.ago))

    post forget_traffic_path(server_key: @key), params: {ip: "203.0.113.7"}

    assert_equal [nil, nil], TrafficRequest.pluck(:ip)
    assert_match "Still to send: a deletion.", status_of(@alpha)

    TrafficSetting.for_update(@alpha).answered!({"settings" => {"enabled" => true}})
    assert_match "Sending a deletion", status_of(@alpha)
  end

  test "what is not an address deletes nothing" do
    record_traffic(@alpha, traffic_line("a", at: 1.hour.ago))

    post forget_traffic_path(server_key: @key), params: {ip: "203.0.113.0/24"}

    assert_equal ["203.0.113.7"], TrafficRequest.pluck(:ip)
    assert_match "one IP address", flash[:alert]
  end

  test "deleting everything on one server leaves the other and other orgs" do
    [@alpha, @beta, servers(:gamma)].each { |server| record_traffic(server, traffic_line("a", at: 1.hour.ago)) }

    delete clear_traffic_path(server_key: @key), params: {server: @beta.key}

    assert_equal [@alpha.id, servers(:gamma).id].sort, TrafficRequest.pluck(:server_id).sort
  end

  test "a server of another org cannot be named" do
    save(server: servers(:gamma), enabled: "1")

    assert_empty wanted(servers(:gamma))
  end

  test "a member can neither see nor do any of it" do
    record_traffic(@alpha, traffic_line("a", at: 1.hour.ago))
    sign_in_as(email: users(:contractor).email)

    get traffic_settings_path(server_key: @key)
    assert_response :redirect
    get traffic_settings_status_path(server_key: @key)
    assert_response :redirect
    patch traffic_settings_path(server_key: @key), params: {settings: {enabled: "1"}, was: {enabled: "0"}}
    post forget_traffic_path(server_key: @key), params: {ip: "203.0.113.7"}
    delete clear_traffic_path(server_key: @key)

    assert_empty wanted(@alpha)
    assert_equal ["203.0.113.7"], TrafficRequest.pluck(:ip)

    get traffic_path(server_key: @key)
    assert_no_match "Configurations", response.body
  end

  private

  def all_org_servers = Server.where(org_id: @alpha.org_id)

  def status_of(server)
    get traffic_settings_status_path(server_key: @key, params: {server: server.key})

    Nokogiri::HTML5.fragment(response.body).text
  end
end
