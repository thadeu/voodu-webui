# frozen_string_literal: true

# Components::Waf::TrialButton — the end of a trial, where the numbers are.
class Components::Waf::TrialButton < Components::Base
  def initialize(rule:)
    @rule = rule
  end

  def view_template
    form(
      method: "post", action: enforce_waf_rule_path(id: @rule.id), class: "inline-flex",
      data: {turbo_frame: "_top", turbo_confirm: "Requests that match #{@rule.name} are refused from now on.", turbo_confirm_theme: "danger"}
    ) do
      input(type: "hidden", name: "_method", value: "patch")
      input(type: "hidden", name: "authenticity_token", value: form_authenticity_token)
      button(type: "submit", class: "inline-flex items-center min-h-10 vmd:min-h-0 text-[12.5px] text-voodu-link hover:underline cursor-pointer") do
        (@rule.action == "slow_down") ? "Start slowing down" : "Start blocking"
      end
    end
  end
end
