# frozen_string_literal: true

# Components::Traffic::KpiCard — one number, how it moved, and its shape.
class Components::Traffic::KpiCard < Components::Base
  def initialize(label:, value:, title:, color:, points:, delta: nil, wide: false)
    @label = label
    @value = value
    @title = title
    @color = color
    @points = points
    @delta = delta
    @wide = wide
  end

  def view_template
    render Components::UI::Card.new(class: tokens("min-w-0", @wide && "col-span-2 vmd:col-span-1"), content_class: "p-3.5 flex flex-col gap-1.5") do
      span(class: "text-[12px] text-voodu-text-2") { @label }
      span(class: "text-[24px] vmd:text-[26px] font-semibold leading-none tracking-tight text-voodu-text", "aria-label": @title) { @value }
      span(class: tokens("text-[11.5px] min-h-4 leading-4", delta_class)) { delta_text }

      div(class: "mt-1 h-9") { spark if @points.any? { |point| point[:value].positive? } }
    end
  end

  private

  def spark = render(Components::UI::Sparkline.new(points: @points, color: @color, height: 36, labels: false))

  def delta_text = @delta&.fetch(:text)

  def delta_class = @delta&.dig(:bad) ? "text-voodu-red" : "text-voodu-muted"
end
