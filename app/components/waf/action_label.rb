# frozen_string_literal: true

# Components::Waf::ActionLabel — what a rule does, with a dot of its color.
class Components::Waf::ActionLabel < Components::Base
  NAMES = {"block" => "Block", "slow_down" => "Slow down", "record" => "Record", "allow" => "Allow"}.freeze

  COLORS = {
    "block" => "bg-voodu-red", "slow_down" => "bg-voodu-amber", "record" => "bg-voodu-blue", "allow" => "bg-voodu-green"
  }.freeze

  def initialize(action:, label: nil)
    @action = action
    @label = label
  end

  def view_template
    span(class: "inline-flex items-center gap-1.5 whitespace-nowrap text-[12.5px] text-voodu-text-2") do
      span(class: tokens("w-1.5 h-1.5 rounded-full shrink-0", COLORS.fetch(@action)), "aria-hidden": "true")
      plain(@label || NAMES.fetch(@action))
    end
  end
end
