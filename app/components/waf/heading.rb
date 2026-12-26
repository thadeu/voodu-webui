# frozen_string_literal: true

# Components::Waf::Heading — the title, the mode, and New rule.
class Components::Waf::Heading < Components::Base
  CELL = "inline-flex flex-1 vmd:flex-none items-center justify-center px-3 h-10 vmd:h-8 text-[12px] font-medium whitespace-nowrap " \
         "border-l first:border-l-0 border-voodu-border transition-colors cursor-pointer"

  LABELS = {"off" => "Off", "record" => "Record only", "block" => "Block"}.freeze

  def initialize(data:)
    @data = data
  end

  def view_template
    page = Components::UI::PageHeader.new(title: "Traffic WAF").with_subtitle do
      p(class: "m-0 mt-1 text-[12.5px] text-voodu-muted") { "Runs on your servers, inside Caddy, before a request reaches your app" }
    end

    page.with_actions { actions } if @data.manage?

    render page
  end

  private

  def actions
    div(class: "flex flex-col vmd:flex-row vmd:items-center gap-2 w-[calc(100vw-28px)] vmd:w-auto") do
      modes

      a(
        href: new_waf_rule_path,
        class: "inline-flex items-center justify-center gap-1.5 px-3 h-10 vmd:h-8 text-[12px] font-medium no-underline " \
               "bg-voodu-btn-accent text-voodu-on-accent hover:bg-voodu-btn-accent-hover"
      ) do
        render Icon::PlusOutline.new(class: "w-3.5 h-3.5")
        plain "New rule"
      end
    end
  end

  def modes
    form(
      method: "post", action: waf_path, role: "group", "aria-label": "Protection mode",
      class: "flex border border-voodu-border bg-voodu-surface"
    ) do
      input(type: "hidden", name: "_method", value: "patch")
      input(type: "hidden", name: "authenticity_token", value: form_authenticity_token)

      LABELS.each { |mode, label| mode_button(mode, label) }
    end
  end

  def mode_button(mode, label)
    active = mode == @data.mode

    button(
      type: "submit", name: "mode", value: mode, "aria-pressed": active.to_s,
      class: tokens(CELL, active ? "bg-voodu-accent-dim text-voodu-accent-2" : "text-voodu-text-2 hover:bg-voodu-surface-2")
    ) { label }
  end
end
