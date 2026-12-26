# frozen_string_literal: true

# Components::Traffic::ResponseCard — requests over time, stacked by response.
#
# Bars and not lines: these are counts of separate hours, and a line between
# two of them would draw requests that nobody made.
#
# The toggles above are the legend AND the filter, each with its number, so no
# color has to be read alone.
class Components::Traffic::ResponseCard < Components::Base
  def initialize(data:)
    @data = data
  end

  def view_template
    render Components::UI::SectionCard.new(title: "Requests by response") do
      div(class: "p-3.5 flex flex-col gap-4") do
        toggles
        @data.empty? ? nothing : chart
      end
    end
  end

  private

  def toggles
    div(class: "grid grid-cols-2 vmd:flex vmd:flex-wrap gap-2") do
      @data.responses.each { |row| toggle(row) }
    end
  end

  def toggle(row)
    render Components::Traffic::Link.new(
      query: @data.toggle(:response, row.value), "aria-pressed": row.selected.to_s, role: "button",
      class: tokens(
        "flex flex-col gap-1 px-3 py-2 vmd:min-w-[150px] no-underline border transition-colors",
        row.selected ? "border-voodu-accent-line bg-voodu-accent-dim" : "border-voodu-border hover:bg-voodu-surface-2",
        ("opacity-55" if row.dimmed)
      )
    ) do
      span(class: "inline-flex items-center gap-1.5 text-[11.5px] text-voodu-text-2") do
        span(class: "w-2 h-2 shrink-0", style: "background: #{TrafficPageData::RESPONSES.fetch(row.value).last}")
        plain row.label
      end
      span(class: "text-[13px] text-voodu-text tabular-nums") do
        plain @data.number(row.count)
        span(class: "text-voodu-muted") { " · #{@data.percent(row.share)}" }
      end
    end
  end

  def nothing
    p(class: "m-0 h-[200px] flex items-center justify-center text-center text-[13px] text-voodu-muted") do
      @data.filtered? ? "No requests match these filters in the #{@data.range.label}." : "No requests in the #{@data.range.label}."
    end
  end

  def chart
    div(class: "flex gap-2") do
      scale
      div(class: "flex-1 min-w-0") do
        plot
        time_axis
      end
    end
  end

  def scale
    div(class: "flex flex-col justify-between h-[200px] text-[10.5px] text-voodu-muted text-right tabular-nums", "aria-hidden": "true") do
      [@data.axis_top, @data.axis_top / 2.0, 0].each { |value| span(class: "leading-none") { @data.compact(value) } }
    end
  end

  def plot
    div(role: "img", "aria-label": summary, class: "relative flex items-stretch h-[200px] border-b border-voodu-border-2") do
      [0, 50].each { |top| div(class: "absolute inset-x-0 border-t border-voodu-border pointer-events-none", style: "top: #{top}%") }

      @data.bars.each_with_index { |bar, index| column(bar, index) }
    end
  end

  # The whole column takes the pointer, not only the painted part: a quiet hour
  # is three pixels high and still has something to say.
  def column(bar, index)
    div(
      class: tokens("traffic-bar flex-1 min-w-0 flex flex-col-reverse px-px vmd:px-[2px] hover:bg-voodu-hover", edge(index)),
      data: {tooltip: bar[:title]}
    ) do
      bar[:parts].each do |part|
        div(class: "traffic-bar-part shrink-0", style: "height: #{part[:height].round(2)}%; background: #{part[:color]}")
      end
    end
  end

  # A label centered on the first or the last bar would leave the card.
  def edge(index)
    third = @data.bars.size / 3
    return "tooltip-start" if index < third

    "tooltip-end" if index >= @data.bars.size - third
  end

  def time_axis
    div(class: "relative h-5 mt-1 text-[10.5px] text-voodu-muted", "aria-hidden": "true") do
      @data.ticks.each do |position, label|
        span(class: "absolute whitespace-nowrap", style: "left: #{position.round(2)}%") { label }
      end
    end
  end

  def summary
    busiest = @data.bars.max_by { |bar| bar[:total] }

    "Requests over the #{@data.range.label}. Busiest: #{busiest[:title]}"
  end
end
