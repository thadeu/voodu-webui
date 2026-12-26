# frozen_string_literal: true

module WafTestHelper
  def waf_rule(org, name: "Rule", action: "block", path: "/admin", trial: false, enabled: true, **fields)
    payload = {
      "name" => name, "action" => action, "when" => [{"field" => "path", "op" => "starts_with", "values" => [path]}],
      "trial_since" => (Time.current.utc.iso8601 if trial)
    }

    org.waf_rules.create!(payload: payload.merge(fields.stringify_keys), enabled: enabled)
  end
end
