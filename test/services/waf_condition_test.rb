# frozen_string_literal: true

require "test_helper"

class WafConditionTest < ActiveSupport::TestCase
  CASES = JSON.parse(Rails.root.join("test/fixtures/files/waf_cases.json").read)

  # What a server records of each request, by field.
  RECORDED = {"path" => "path", "ip" => "ip", "country" => "country", "method" => "method", "browser" => "browser"}.freeze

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
