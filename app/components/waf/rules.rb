# frozen_string_literal: true

# Components::Waf::Rules — the rules somebody wrote, in the order they are heard.
class Components::Waf::Rules < Components::Base
  def initialize(data:)
    @data = data
  end

  def view_template
    render Components::UI::SectionCard.new(title: "Your rules") do
      @data.rules.any? ? list : empty
    end
  end

  private

  def list
    p(class: "m-0 px-3.5 py-2.5 text-[12.5px] text-voodu-muted border-b border-voodu-border") do
      "Checked from top to bottom, before the ready-made ones. The first one that allows or blocks decides."
    end

    table(class: "hidden vmd:table w-full table-fixed border-collapse text-[12.5px]") do
      thead { head_row }
      tbody { @data.rules.each_with_index { |rule, index| rule_row(rule, index) } }
    end

    ul(class: "vmd:hidden m-0 p-0 list-none") { @data.rules.each_with_index { |rule, index| rule_item(rule, index) } }
  end

  # On a phone six columns leave no room for any of them.
  def rule_item(rule, index)
    li(class: tokens("px-3.5 py-2 border-b last:border-b-0 border-voodu-border", ("opacity-60" unless rule.enabled?))) do
      div(class: "flex items-center gap-2") do
        div(class: "flex-1 min-w-0") { name(rule) }
        order(rule, index) if reorder?
        switch(rule)
      end

      div(class: "flex flex-col gap-1 text-[12px] leading-relaxed text-voodu-muted break-words") do
        note(rule)
        span { "#{@data.summary(rule)} · #{@data.where(rule)}" }

        div(class: "flex flex-wrap items-center gap-x-3 min-h-8") do
          decision(rule)
          span(class: "ml-auto tabular-nums") { "#{@data.number(@data.matches_of(rule))} in 24h" }
        end
      end
    end
  end

  def head_row
    tr(class: "text-[11.5px] text-voodu-muted border-b border-voodu-border") do
      heading("Rule", "text-left w-[24%]")
      heading("When", "text-left")
      heading("Hosts", "text-left w-[16%]")
      heading("Then", "text-left w-[130px]")
      heading("Matches", "text-right w-[90px]")
      heading("On", "text-right w-[62px]")
    end
  end

  def heading(text, classes) = th(scope: "col", class: tokens("px-3.5 py-2 font-medium", classes)) { text }

  def rule_row(rule, index)
    tr(class: tokens("border-b last:border-b-0 border-voodu-border align-top", ("opacity-60" unless rule.enabled?))) do
      th(scope: "row", class: "px-3.5 py-2.5 font-normal text-left") { who(rule, index) }
      td(class: "px-3.5 py-2.5 text-voodu-text-2 break-words") { @data.summary(rule) }
      td(class: "px-3.5 py-2.5 text-voodu-text-2 break-words") { @data.where(rule) }
      td(class: "px-3.5 py-2.5") { decision(rule) }
      td(class: "px-3.5 py-2.5 text-right tabular-nums text-voodu-text-2") { @data.number(@data.matches_of(rule)) }
      td(class: "px-3.5 py-0.5 text-right") { switch(rule) }
    end
  end

  def who(rule, index)
    div(class: "flex items-start gap-1.5") do
      div(class: "flex-1 min-w-0") do
        name(rule)
        note(rule)
      end

      order(rule, index) if reorder?
    end
  end

  def reorder? = @data.manage? && @data.rules.many?

  def name(rule)
    return span(class: "text-voodu-text break-words") { rule.name } unless @data.manage?

    a(
      href: edit_waf_rule_path(id: rule.id), data: {turbo_frame: "_top"},
      class: "group/edit inline-flex items-center gap-2 min-h-10 vmd:min-h-0 max-w-full text-voodu-text no-underline"
    ) do
      span(class: "min-w-0 break-words") { rule.name }
      render Components::Waf::EditHint.new
    end
  end

  def note(rule)
    text, urgent = @data.note_of(rule)

    div(class: tokens("text-[11.5px]", urgent ? "text-voodu-amber" : "text-voodu-muted")) { text } if text
  end

  def decision(rule)
    render Components::Waf::ActionLabel.new(action: rule.effective_action)
    render Components::Waf::TrialButton.new(rule: rule) if rule.trial? && rule.enabled? && @data.manage?
  end

  def order(rule, index)
    div(class: "flex shrink-0") do
      move(rule, "up", :ChevronUpOutline) if index.positive?
      move(rule, "down", :ChevronDownOutline) if index < @data.rules.size - 1
    end
  end

  def move(rule, to, icon)
    form(method: "post", action: move_waf_rule_path(id: rule.id), data: {turbo_frame: Views::Waf::Index.frame_id("rules")}) do
      input(type: "hidden", name: "_method", value: "patch")
      input(type: "hidden", name: "authenticity_token", value: form_authenticity_token)
      input(type: "hidden", name: "to", value: to)
      button(
        type: "submit", "aria-label": "Move #{rule.name} #{to}",
        class: "inline-flex items-center justify-center w-9 h-10 vmd:w-6 vmd:h-6 text-voodu-muted hover:text-voodu-text cursor-pointer"
      ) { render Icon.const_get(icon).new(class: "w-3.5 h-3.5") }
    end
  end

  def switch(rule)
    render Components::Waf::RuleSwitch.new(
      name: rule.name, href: toggle_waf_rule_path(id: rule.id), on: rule.enabled?, manage: @data.manage?, block: "rules"
    )
  end

  def empty
    div(class: "flex flex-col items-center gap-1.5 px-4 py-10 text-center") do
      render Icon::ShieldCheckOutline.new(class: "w-5 h-5 text-voodu-muted-2", "aria-hidden": "true")
      p(class: "m-0 text-[13px] text-voodu-text-2") { "No rules yet" }
      p(class: "m-0 max-w-[46ch] text-[12.5px] text-voodu-muted") do
        "Write one here, or filter Traffic Analytics by what bothers you and create it from there."
      end
      if @data.manage?
        a(href: new_waf_rule_path, data: {turbo_frame: "_top"}, class: "inline-flex items-center min-h-10 vmd:min-h-0 text-[12.5px] text-voodu-link no-underline hover:underline") { "New rule" }
      end
    end
  end
end
