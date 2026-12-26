# frozen_string_literal: true

# Components::Waf::RuleSwitch — turns a rule on or off, and answers with its own
# block only. Whoever may not change it reads the state instead.
class Components::Waf::RuleSwitch < Components::Base
  def initialize(name:, href:, on:, manage:, block:)
    @name = name
    @href = href
    @on = on
    @manage = manage
    @block = block
  end

  def view_template
    return span(class: "text-[12.5px] text-voodu-muted") { @on ? "On" : "Off" } unless @manage

    form(
      method: "post", action: @href, class: "inline-flex",
      data: {controller: "auto-submit", action: "change->auto-submit#submit", turbo_frame: Views::Waf::Index.frame_id(@block)}
    ) do
      input(type: "hidden", name: "_method", value: "patch")
      input(type: "hidden", name: "authenticity_token", value: form_authenticity_token)

      label(class: "inline-flex items-center justify-end min-h-10 min-w-10 cursor-pointer") do
        render Components::UI::Switch.new(name: "enabled", value: "1", checked: @on, "aria-label": @name)
      end
    end
  end
end
