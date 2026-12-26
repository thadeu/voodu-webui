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
      div(class: "px-3.5 vmd:px-6 py-4 vmd:py-5 flex flex-col gap-4") do
        render Components::UI::PageHeader.new(title: title)

        div(class: "grid grid-cols-1 vmd:grid-cols-[minmax(0,1fr)_320px] gap-4 items-start") do
          div(class: "flex flex-col gap-4 min-w-0") do
            render (rule.only_cloudflare? ? Components::Waf::CloudflareFields : Components::Waf::RuleFields).new(form: @form)
            manage if rule.persisted?
          end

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

  def test
    aside(class: "vmd:sticky vmd:top-4") do
      turbo_frame_tag(WafRulesController::TEST_FRAME) do
        render Components::Waf::TestResult.new(rule: rule, servers: @form.servers, my_ip: request.remote_ip)
      end
    end
  end

  def manage
    div(class: "flex flex-col vmd:flex-row gap-2") do
      if rule.trial?
        action(rule.start_label, enforce_waf_rule_path(id: rule.id), confirm: rule.start_warning)
      elsif rule.action.in?(WafRule::TRIABLE)
        action("Back to recording only", try_out_waf_rule_path(id: rule.id))
      end

      action("Delete rule", waf_rule_path(id: rule.id), verb: "delete", variant: :danger, confirm: "Delete #{rule.name}?")
    end
  end

  def action(label, href, verb: "patch", variant: :secondary, confirm: nil)
    form(method: "post", action: href, data: {turbo_confirm: confirm, turbo_confirm_theme: ("danger" if confirm)}.compact) do
      input(type: "hidden", name: "_method", value: verb)
      input(type: "hidden", name: "authenticity_token", value: form_authenticity_token)
      render(Components::UI::Button.new(type: :submit, variant: variant, class: "w-full vmd:w-auto h-10 vmd:h-9")) { label }
    end
  end
end
