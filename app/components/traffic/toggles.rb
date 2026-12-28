# frozen_string_literal: true

# Components::Traffic::Toggles — a row of filters that is also the legend: each
# value with its color and its number, so no color has to be read alone.
class Components::Traffic::Toggles < Components::Base
  # colors — {value => css color}
  def initialize(data:, dimension:, rows:, colors:)
    @data = data
    @dimension = dimension
    @rows = rows
    @colors = colors
  end

  def view_template
    div(class: "grid grid-cols-2 vmd:flex vmd:flex-wrap gap-1.5 vmd:gap-2") { @rows.each { |row| toggle(row) } }
  end

  private

  def toggle(row)
    render Components::Traffic::Link.new(
      query: @data.toggle(@dimension, row.value), "aria-pressed": row.selected.to_s, role: "button",
      class: tokens(
        "flex flex-wrap items-center gap-x-2 px-2.5 py-1.5 min-h-11 vmd:min-h-8 text-[12px] tabular-nums no-underline border transition-colors",
        row.selected ? "border-voodu-accent-line bg-voodu-accent-dim" : "border-voodu-border hover:bg-voodu-surface-2",
        ("opacity-55" if row.dimmed)
      )
    ) do
      span(class: "w-2 h-2 shrink-0", style: "background: #{@colors.fetch(row.value)}")
      span(class: "text-voodu-text-2") { row.label }
      span(class: "font-medium text-voodu-text") { @data.number(row.count) }
      span(class: "text-voodu-muted") { @data.percent(row.share) }
    end
  end
end
