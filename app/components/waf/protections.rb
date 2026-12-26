# frozen_string_literal: true

# Components::Waf::Protections — the ready-made rules, one switch each.
class Components::Waf::Protections < Components::Base
  def initialize(data:)
    @data = data
  end

  def view_template
    card = Components::UI::SectionCard.new(title: "Ready-made protections")
      .with_action { span(class: "text-[12px] text-voodu-muted") { "Matches, 24h" } }

    render card do
      p(class: "m-0 px-3.5 py-2.5 text-[12.5px] text-voodu-muted border-b border-voodu-border") do
        "Turn on what you need. Each one starts by only recording for 24 hours, then you decide."
      end

      @data.protections.each { |definition, rule| row(definition, rule) }
    end
  end

  private

  def row(definition, rule)
    on = rule&.enabled? || false

    div(class: "flex items-center gap-3 vmd:gap-4 px-3.5 py-2.5 border-b last:border-b-0 border-voodu-border") do
      div(class: "flex-1 min-w-0") do
        div(class: "text-[13px] font-medium text-voodu-text") { definition.name }
        div(class: "mt-0.5 text-[12px] leading-relaxed text-voodu-muted") { definition.description }
        state(rule, class: "mt-1 flex vmd:hidden flex-wrap items-center gap-x-3") if on
      end

      state(rule, class: "hidden vmd:flex flex-col items-start w-[130px] shrink-0") if on

      span(class: "w-11 vmd:w-16 shrink-0 text-right text-[13px] tabular-nums text-voodu-text-2") { on ? @data.number(@data.matches_of(rule)) : "–" }

      render Components::Waf::RuleSwitch.new(
        name: definition.name, href: waf_protection_path(key: definition.key), on: on, manage: @data.manage?, block: "protections"
      )
    end
  end

  def state(rule, **attrs)
    div(**attrs) do
      render Components::Waf::ActionLabel.new(action: rule.effective_action)
      render Components::Waf::TrialButton.new(rule: rule) if rule.trial? && @data.manage?
    end
  end
end
