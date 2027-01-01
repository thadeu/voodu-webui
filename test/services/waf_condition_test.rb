# frozen_string_literal: true

require "test_helper"

class WafConditionTest < ActiveSupport::TestCase
  CASES = JSON.parse(Rails.root.join("test/fixtures/files/waf_cases.json").read)

  # What a server records of each request, by field.
  RECORDED = {"path" => "path", "ip" => "ip", "country" => "country", "method" => "method", "browser" => "browser", "host" => "host"}.freeze

  test "a condition decides here as it does in Caddy" do
    CASES["matches"].each do |entry|
      condition = WafCondition.from(entry["when"])
      value = entry["request"][RECORDED.fetch(condition.field)]

      assert_nil condition.error, entry["name"]
      assert_equal entry["match"], condition.match?(value), entry["name"]
    end
  end

  test "what a server refuses is refused here first" do
    CASES["refused"].each { |entry| assert WafCondition.from(entry["when"]).error, entry["name"] }
  end

  test "typed text becomes the values a server reads" do
    {
      ["country", "Brazil, us\nunited kingdom"] => %w[BR US GB],
      ["method", "post, Put"] => %w[POST PUT],
      ["ip", " 10.0.0.1 ,10.0.0.1,, 10.0.0.0/8"] => %w[10.0.0.1 10.0.0.0/8],
      ["country", "Atlantis"] => %w[ATLANTIS]
    }.each do |(field, text), values|
      assert_equal values, WafCondition.parse(field: field, op: "is", text: text).values
    end
  end

  test "a regex is one value, comma and case included" do
    assert_equal ["^/A{1,3}$"], WafCondition.parse(field: "path", op: "matches", text: " ^/A{1,3}$ ").values
    assert_empty WafCondition.parse(field: "path", op: "matches", text: " ").values
    assert_equal ["a.test", "*.b.test"], WafCondition.parse(field: "host", op: "is", text: "A.test, *.B.test").values
    assert WafCondition.new(field: "path", op: "matches", values: ["a" * 501]).error
    assert WafCondition.new(field: "path", op: "matches", values: ["\\C"]).error, "only this side reads it"
  end

  test "a country by its name goes as codes" do
    united = WafCondition.parse(field: "country", op: "contains", text: "united")

    assert_nil united.error
    assert_equal ["is", true], united.wire.then { |wire| [wire["op"], (%w[US GB AE] - wire["values"]).empty?] }
    assert_equal [true, false, false], ["US", "BR", nil].map { |code| united.match?(code) }
    assert_equal "Country contains united", united.to_s

    others = WafCondition.new(field: "country", op: "not_matches", values: ["^bra(z|s)il$"])
    assert_equal({"field" => "country", "op" => "is_not", "values" => ["BR"]}, others.wire)
    assert_equal [false, true, false], ["BR", "US", nil].map { |code| others.match?(code) }

    assert_match "finds no country", WafCondition.parse(field: "country", op: "contains", text: "united, atlantis").error
  end

  test "what the first servers read, and what the past can answer" do
    schema = ->(field, op, value = "a") { WafCondition.new(field: field, op: op, values: [value]).schema }

    assert_equal [1, 1, 1], [schema.call("path", "contains"), schema.call("browser", "not_contains"), schema.call("country", "starts_with", "B")]
    assert_equal [2, 2, 2], [schema.call("host", "is"), schema.call("path", "ends_with"), schema.call("browser", "is")]

    testable = [%w[browser contains], %w[browser starts_with], %w[host matches], %w[proxy is]].map { |field, op| WafCondition.new(field: field, op: op, values: ["a"]).testable? }
    assert_equal [true, false, true, false], testable
  end

  test "an address that was already deleted matches nothing" do
    assert_not WafCondition.new(field: "ip", op: "is_not", values: ["10.0.0.1"]).match?(nil)
  end

  test "it reads as a sentence, and hides addresses when asked" do
    assert_equal "Country is not Brazil or United States", WafCondition.new(field: "country", op: "is_not", values: %w[BR US]).to_s
    assert_equal "Path is /a, /b, or 3 more".delete(",").squeeze(" "),
      WafCondition.new(field: "path", op: "is", values: %w[/a /b /c /d /e]).to_s.delete(",")

    addresses = WafCondition.new(field: "ip", op: "is", values: %w[203.0.113.7 203.0.113.8])
    assert_match "203.0.113.7", addresses.to_s
    assert_equal "Client IP is 2 addresses", addresses.to_s(hide_ips: true)
  end
end
