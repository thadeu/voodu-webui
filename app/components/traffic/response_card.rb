# frozen_string_literal: true

# Components::Traffic::ResponseCard — requests over time, stacked by response.
#
# Bars and not lines: these are counts of separate hours, and a line between
# two of them would draw requests that nobody made.
#
# The toggles above are the legend AND the filter, each with its number, so no
# color has to be read alone. One bar at a time says what is inside it: under a
# pointer, under a finger, or with the arrow keys. A finger can slide over the
# bars, and what it stops on stays open.
class Components::Traffic::ResponseCard < Components::Base
  PLOT_ACTIONS = "pointerdown->traffic-chart#press pointermove->traffic-chart#move pointerup->traffic-chart#release " \
                 "pointercancel->traffic-chart#clear pointerleave->traffic-chart#leave " \
                 "keydown->traffic-chart#key blur->traffic-chart#clear"

  def initialize(data:)
    @data = data
  end

  def view_template
    div(data: {controller: "traffic-chart", action: "pointerdown@document->traffic-chart#outside"}) do
      render(Components::UI::SectionCard.new(title: "Requests by response")) do
        div(class: "p-3.5 flex flex-col gap-3.5") do
          toggles
          @data.empty? ? nothing : chart
        end
      end
    end
  end

  private

  def toggles
    render Components::Traffic::Toggles.new(
      data: @data, dimension: :response, rows: @data.responses, colors: TrafficPageData::RESPONSES.transform_values(&:last)
    )
  end

  def nothing = render(Components::Traffic::Empty.new(data: @data, icon: :ChartBarOutline, height: "h-[225px]"))

  def chart
    div(class: "flex gap-2") do
      scale
      div(class: "relative flex-1 min-w-0") do
        plot
        time_axis
        tooltip
      end
    end
  end

  def scale
    div(class: "flex flex-col justify-between h-[200px] text-[10.5px] text-voodu-muted text-right tabular-nums", "aria-hidden": "true") do
      [@data.axis_top, @data.axis_top / 2.0, 0].each { |value| span(class: "leading-none") { @data.compact(value) } }
    end
  end

  def plot
    div(
      role: "group", tabindex: "0", "aria-label": "#{summary}. Use the arrow keys to read each bar.",
      data: {action: PLOT_ACTIONS, traffic_chart_target: "plot"},
      class: "relative flex items-stretch h-[200px] touch-pan-y select-none border-b border-voodu-border-2"
    ) do
      [0, 50].each { |top| div(class: "absolute inset-x-0 border-t border-voodu-border pointer-events-none", style: "top: #{top}%") }

      @data.bars.each { |bar| column(bar) }
    end
  end

  # The whole column takes the pointer, not only the painted part: a quiet hour
  # is three pixels high and still has something to say.
  def column(bar)
    div(
      class: "relative flex-1 min-w-0 flex flex-col-reverse items-center data-[active]:bg-voodu-surface-3",
      data: {traffic_chart_target: "bar", at: bar[:start].to_i, reading: reading(bar).to_json}
    ) do
      bar[:parts].each do |part|
        div(
          class: "traffic-bar-part shrink-0 w-2/3 vmd:w-[56%] max-w-6",
          style: "height: #{part[:height].round(2)}%; background: #{part[:color]}"
        )
      end
    end
  end

  # What the tooltip says about one bar. {family => [requests, share]}
  def reading(bar)
    parts = bar[:parts].to_h { |part| [part[:family], [@data.number(part[:count]), @data.percent(part[:count].fdiv(bar[:total]))]] }

    {name: bar[:name], total: @data.count_label(bar[:total], "request"), parts: parts}
  end

  # Every row is here, and the script only fills in and hides: the colors and the
  # names stay in one place. Top to bottom, like the bar.
  def tooltip
    div(
      hidden: true, role: "status", data: {traffic_chart_target: "tooltip"},
      class: "absolute top-0 left-0 z-10 pointer-events-none min-w-[190px] px-3 py-2.5 whitespace-nowrap tabular-nums " \
             "text-[12px] border border-voodu-border-2 bg-voodu-surface-2 shadow-lg"
    ) do
      div(class: "flex items-baseline justify-between gap-5") do
        span(class: "text-voodu-muted", data: {traffic_chart_target: "name"})
        span(class: "font-medium text-voodu-text", data: {traffic_chart_target: "total"})
      end

      TrafficPageData::RESPONSES.keys.reverse_each { |family| tooltip_row(family) }
    end
  end

  def tooltip_row(family)
    div(hidden: true, class: "flex items-center gap-2 mt-1.5 [&[hidden]]:hidden", data: {traffic_chart_target: "row", family: family}) do
      span(class: "w-2 h-2 shrink-0", style: "background: #{TrafficPageData::RESPONSES.fetch(family).last}")
      span(class: "flex-1 text-voodu-text-2") { @data.label_for(:response, family) }
      span(class: "font-medium text-voodu-text", data: {part: "count"})
      span(class: "w-11 text-right text-voodu-muted", data: {part: "share"})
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

    "Requests, #{@data.window.label}. Busiest: #{busiest[:title]}"
  end
end
