# frozen_string_literal: true

# Components::Waf::Stats — what the rules did in the last 24 hours.
class Components::Waf::Stats < Components::Base
  def initialize(data:)
    @data = data
  end

  def view_template
    div(class: "grid grid-cols-2 vmd:grid-cols-4 gap-3 vmd:gap-4") do
      @data.stats.each { |label, count, note| card(label, count, note) }
    end
  end

  private

  def card(label, count, note)
    div(class: "min-w-0 px-3.5 py-3 border border-voodu-border bg-voodu-surface") do
      div(class: "text-[12px] text-voodu-text-2") { label }
      div(class: "mt-1 text-[24px] font-semibold leading-tight tabular-nums text-voodu-text") { @data.number(count) }
      div(class: "mt-1 text-[11.5px] text-voodu-muted") { note }
    end
  end
end
