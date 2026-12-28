# frozen_string_literal: true

# New rule and Edit rule: the form, and beside it the test on the last 24 hours,
# which follows what is typed.
class Views::Waf::RuleForm < Views::Base
  def initialize(current_path:, form:, servers: [], current_server: nil)
    @current_path = current_path
    @servers = servers
    @current_server = current_server
    @form = form
  end

  def view_template
    render Components::Layouts::Dashboard.new(
      current_path: @current_path, servers: @servers, current_server: @current_server,
      breadcrumb: overview_crumbs({label: "Traffic", href: traffic_path}, {label: "WAF", href: waf_path}, {label: title})
    ) do
      div(class: "group/page px-3.5 vmd:px-6 py-4 vmd:py-5 flex flex-col gap-4") do
        heading

        div(class: "grid grid-cols-1 vmd:grid-cols-[minmax(0,1fr)_320px] gap-4 items-start") do
          render (rule.only_cloudflare? ? Components::Waf::CloudflareFields : Components::Waf::RuleFields).new(form: @form)
          test
        end
      end
    end
  end

  private

  def rule = @form.rule

  def title
    return rule.name if rule.protection

    rule.persisted? ? "Edit rule" : "New rule"
  end

  def heading
    page = Components::UI::PageHeader.new(title: title)
    page.with_actions { manage } if rule.persisted?

    render page
  end

  def test
    aside(class: "vmd:sticky vmd:top-4") do
      turbo_frame_tag(WafRulesController::TEST_FRAME) do
        render Components::Waf::TestResult.new(rule: rule, servers: @form.servers, my_ip: request.remote_ip)
      end
    end
  end

  # What is done to the rule as a whole, away from the buttons that save it.
  def manage
    switch_trial
    delete
  end

  # It works on the saved rule, so it is out of reach while the form has other
  # values: it would throw them away.
  def switch_trial
    div(class: "group-has-[form[data-dirty=true]]/page:invisible") do
      if rule.trial?
        action(rule.start_label, enforce_waf_rule_path(id: rule.id), confirm: rule.start_warning)
      elsif rule.action.in?(WafRule::TRIABLE)
        action("Back to recording only", try_out_waf_rule_path(id: rule.id))
      end
    end
  end

  def delete
    action(
      "Delete rule", waf_rule_path(id: rule.id), verb: "delete", variant: :ghost, icon: :TrashOutline,
      confirm: "Delete #{rule.name}?", class: "hover:!text-voodu-red", data: {discards_changes: true}
    )
  end

  def action(label, href, verb: "patch", variant: :secondary, icon: nil, confirm: nil, data: {}, **button)
    data = data.merge({turbo_confirm: confirm, turbo_confirm_theme: ("danger" if confirm)}.compact)

    form(method: "post", action: href, data: data) do
      input(type: "hidden", name: "_method", value: verb)
      input(type: "hidden", name: "authenticity_token", value: form_authenticity_token)

      render(Components::UI::Button.new(type: :submit, variant: variant, **button, class: tokens("h-10 vmd:h-9", button[:class]))) do
        render Icon.const_get(icon).new(class: "w-3.5 h-3.5") if icon
        span { label }
      end
    end
  end
end
