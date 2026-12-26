# frozen_string_literal: true

require "test_helper"

class TrafficSettingsFormTest < ActiveSupport::TestCase
  fixtures :orgs, :servers

  setup do
    @alpha = servers(:alpha)
    @beta = servers(:beta)
  end

  def form(server: nil) = TrafficSettingsForm.new([@alpha, @beta], server_key: server&.key)

  def report(server, **settings) = TrafficSetting.for_update(server).answered!({"settings" => settings.stringify_keys})

  def wanted(server) = TrafficSetting.of(server).wanted

  # What the browser sends back when nobody touched anything.
  def untouched(form) = TrafficSettingsForm::FIELDS.keys.index_with { |name| form.original(name) }

  test "every option of the server and every alert has a field, and every field a label" do
    names = (TrafficSetting::DEFAULTS.keys + TrafficSetting::LOCAL_DEFAULTS.keys + TrafficAlertSwitches::ALL.keys).sort

    assert_equal names, TrafficSettingsForm::FIELDS.keys.sort
    assert_equal names, TrafficSettingsForm::LABELS.keys.sort
  end

  test "saving a page nobody touched changes nothing, servers that differ included" do
    report(@alpha, enabled: true, ip_hours: 1, ignore_ips: ["10.0.0.1", "10.0.0.2"])
    report(@beta, enabled: false, ip_hours: 48)

    assert_equal [], form.save(untouched(form), untouched(form))
    assert_equal [{}, {}], [wanted(@alpha), wanted(@beta)]
  end

  test "servers that differ show Mixed, and one that agrees shows its value" do
    report(@alpha, ip_hours: 1, request_days: 3)
    report(@beta, ip_hours: 24, request_days: 3)

    assert form.mixed?("ip_hours")
    assert_equal ["", "Mixed"], form.options("ip_hours").first
    assert_equal "3", form.text("request_days")
    assert_equal "1", form(server: @alpha).text("ip_hours")
  end

  test "one change reaches every chosen server, and only that change" do
    report(@alpha, ip_hours: 1)
    report(@beta, ip_hours: 24)
    page = form

    page.save(untouched(page).merge("request_days" => "14"), untouched(page))

    assert_equal [{"request_days" => 14}] * 2, [wanted(@alpha), wanted(@beta)]
  end

  test "picking one server leaves the other alone" do
    page = form(server: @beta)
    page.save(untouched(page).merge("enabled" => "1"), untouched(page))

    assert_equal [{}, {"enabled" => true}], [wanted(@alpha), wanted(@beta)]
  end

  test "each kind of field is stored in the type the server expects" do
    page = form
    page.save(
      untouched(page).merge("ip_mode" => "off", "disk_limit_mb" => "250", "group_paths" => "0", "trusted_proxies" => "10.0.0.0/8, 2001:db8::/32\r\n\r\n192.0.2.1"),
      untouched(page)
    )

    assert_equal(
      {"ip_mode" => "off", "disk_limit_mb" => 250, "group_paths" => false, "trusted_proxies" => ["10.0.0.0/8", "2001:db8::/32", "192.0.2.1"]},
      wanted(@alpha)
    )
  end

  test "a list can be emptied" do
    report(@alpha, ignore_ips: ["10.0.0.1"])
    page = form(server: @alpha)
    page.save(untouched(page).merge("ignore_ips" => ""), untouched(page))

    assert_equal({"ignore_ips" => []}, wanted(@alpha))
  end

  test "one wrong field saves nothing, says which, and keeps what was typed" do
    ["10.0.0.300", "office", "10.0.0.0/255.0.0.0", "10.0.0.0/40", (1..201).map { |i| "10.0.#{i / 250}.#{i % 250}" }.join("\n")].each do |bad|
      page = form
      saved = page.save(untouched(page).merge("ignore_ips" => bad, "enabled" => "1"), untouched(page))

      assert_nil saved, bad.first(20)
      assert_equal ["ignore_ips"], page.errors.keys
      assert_equal bad, page.text("ignore_ips")
      assert_empty wanted(@alpha)
    end
  end

  test "a value outside the options is refused" do
    page = form

    assert_nil page.save(untouched(page).merge("request_days" => "365", "ip_mode" => "root", "enabled" => "yes"), untouched(page))
    assert_equal %w[enabled ip_mode request_days], page.errors.keys.sort
  end

  test "a value set by hand on the server is shown and survives a save" do
    report(@alpha, ip_hours: 48)
    page = form(server: @alpha)

    assert_equal ["48", "48 (set on the server)"], page.options("ip_hours").first
    assert_equal [], page.save(untouched(page), untouched(page))
  end
end
