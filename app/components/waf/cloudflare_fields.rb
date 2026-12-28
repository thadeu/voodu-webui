# frozen_string_literal: true

# Components::Waf::CloudflareFields — "Only through Cloudflare" asks which hosts,
# and nothing else. It always starts by recording (WafCloudflareProof).
class Components::Waf::CloudflareFields < Components::Base
  def initialize(form:)
    @form = form
    @rule = form.rule
  end

  def view_template
    form(
      method: "post", action: @rule.persisted? ? waf_rule_path(id: @rule.id) : waf_rules_path,
      class: "group/rule flex flex-col gap-4 p-3.5 vmd:p-5 border border-voodu-border bg-voodu-surface min-w-0",
      data: Components::UI::UnsavedChanges.form_data(changed: @rule.errors.any?)
    ) do
      input(type: "hidden", name: "_method", value: "patch") if @rule.persisted?
      input(type: "hidden", name: "authenticity_token", value: form_authenticity_token)
      input(type: "hidden", name: "protection", value: @rule.protection)

      problems if @rule.errors.any?
      explanation
      hosts
      buttons

      render Components::UI::UnsavedChanges.new(save: false)
    end
  end

  private

  def problems
    render Components::UI::Callout.new(tone: :danger, title: "The rule was not saved") do
      p(class: "m-0 text-[12.5px] text-voodu-text-2") { @rule.errors.full_messages.to_sentence }
    end
  end

  def explanation
    p(class: "m-0 max-w-[72ch] text-[13px] leading-relaxed text-voodu-text-2") do
      "It looks at who opened the connection, and refuses it with 403 when that is not Cloudflare. A host that is not behind " \
        "Cloudflare would go offline, so it records first, and blocking only starts after requests of each host came through Cloudflare."
    end
  end

  def hosts
    div(class: "flex flex-col gap-1.5") do
      span(class: "text-[12px] text-voodu-text-2") { "Hosts behind Cloudflare" }

      if @form.hosts.empty?
        p(class: "m-0 text-[12.5px] text-voodu-muted") { "No host had traffic yet. They show here after the first requests." }
      else
        render Components::UI::Multiselect.new(
          name: "hosts[]", options: @form.hosts.map { |host| {value: host, label: host} }, selected: @rule.hosts,
          empty_label: "Pick the hosts", all_label: "All of them", group_label: "Hosts", filterable: true,
          trigger_class: tokens(input_classes, "h-10 vmd:h-9 text-[13px]")
        )
      end
    end
  end

  def buttons
    render Components::Waf::SaveBar.new do
      render(Components::UI::Button.new(type: :submit, variant: :primary, size: :md, class: "h-10 vmd:h-9")) { "Save and record only" }
    end
  end
end
