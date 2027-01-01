# frozen_string_literal: true

require "test_helper"

# What a wildcard matches is in waf_cases.json, shared with the server.
class WafHostTest < ActiveSupport::TestCase
  test "a wildcard is only at the start" do
    assert %w[a.test *.a.test localhost].all? { |name| WafHost.valid?(name) }
    assert ["", "*", "*.", "a.*.test", "*a.test", "*.*.a.test", "a.test/x", "a b", "{x}"].none? { |name| WafHost.valid?(name) }
  end

  test "the domains that several hosts share" do
    hosts = %w[eime.clowk.in api.eime.clowk.in api.sandbox.eime.clowk.in ndb.clowk.in a.com.br b.com.br 10.0.0.1 10.1.0.1]

    assert_equal({"*.clowk.in" => 4, "*.eime.clowk.in" => 3}, WafHost.wildcards(hosts))
  end
end
