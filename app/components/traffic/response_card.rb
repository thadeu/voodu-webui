# frozen_string_literal: true

# Components::Traffic::ResponseCard — requests over time, stacked by response.
#
# Bars and not lines: these are counts of separate hours, and a line between
# two of them would draw requests that nobody made.
#
# The toggles above are the legend AND the filter, each with its number, so no
# color has to be read alone. The bar under the pointer is read out in the
# header, where the text never covers the bars beside it.
class Components::Traffic::ResponseCard < Components::Base
  PLOT_ACTIONS = "pointerover->traffic-chart#show click->traffic-chart#show pointerleave->traffic-chart#clear"

  def initialize(data:)
    @data = data
  end

  def view_template
    div(data: {controller: "traffic-chart"}) do
      render(Components::UI::SectionCard.new(title: "Requests by response").with_action { readout }) do
        div(class: "p-3.5 flex flex-col gap-3.5") do
          toggles
          @data.empty? ? nothing : chart
        end
      end
    end
  end

  private

  def readout
    span(data: {traffic_chart_target: "readout"}, class: "text-[12px] text-right text-voodu-text-2 tabular-nums")
  end

  def toggles
    div(class: "grid grid-cols-2 vmd:flex vmd:flex-wrap gap-1.5 vmd:gap-2") { @data.responses.each { |row| toggle(row) } }
  end

  def toggle(row)
    render Components::Traffic::Link.new(
      query: @data.toggle(:response, row.value), "aria-pressed": row.selected.to_s, role: "button",
      class: tokens(
        "flex flex-wrap items-center gap-x-2 px-2.5 py-1.5 min-h-11 vmd:min-h-8 text-[12px] tabular-nums no-underline border transition-colors",
        row.selected ? "border-voodu-accent-line bg-voodu-accent-dim" : "border-voodu-border hover:bg-voodu-surface-2",
        ("opacity-55" if row.dimmed)
      )
    ) do
      span(class: "w-2 h-2 shrink-0", style: "background: #{TrafficPageData::RESPONSES.fetch(row.value).last}")
      span(class: "text-voodu-text-2") { row.label }
      span(class: "font-medium text-voodu-text") { @data.number(row.count) }
      span(class: "text-voodu-muted") { @data.percent(row.share) }
    end
  end

  def nothing = render(Components::Traffic::Empty.new(data: @data, icon: :ChartBarOutline, height: "h-[225px]"))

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
    div(role: "img", "aria-label": summary, data: {action: PLOT_ACTIONS}, class: "relative flex items-stretch h-[200px] border-b border-voodu-border-2") do
      [0, 50].each { |top| div(class: "absolute inset-x-0 border-t border-voodu-border pointer-events-none", style: "top: #{top}%") }

      @data.bars.each { |bar| column(bar) }
    end
  end

  # The whole column takes the pointer, not only the painted part: a quiet hour
  # is three pixels high and still has something to say.
  def column(bar)
    div(class: "relative flex-1 min-w-0 flex flex-col-reverse items-center hover:bg-voodu-surface-3", data: {readout: bar[:title]}) do
      bar[:parts].each do |part|
        div(
          class: "traffic-bar-part shrink-0 w-2/3 vmd:w-[56%] max-w-6",
          style: "height: #{part[:height].round(2)}%; background: #{part[:color]}"
        )
      end
    end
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
