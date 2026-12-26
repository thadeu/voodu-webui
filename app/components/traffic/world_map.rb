# frozen_string_literal: true

# Components::Traffic::WorldMap — where requests come from.
#
# The shapes live in public/world-110m.svg and are referenced with <use>, so the
# page carries one short line per country that has traffic instead of 110 KB of
# coordinates every 30 seconds.
#
# A map cannot be read without a pointer, nor by a screen reader, so it never
# holds anything alone: the same numbers are in the list beside it.
class Components::Traffic::WorldMap < Components::Base
  SHAPES = "/world-110m.svg"
  STEPS = 1..5

  def initialize(data:)
    @data = data
  end

  def view_template
    render(Components::UI::SectionCard.new(title: "Where requests come from").with_action { legend }) do
      div(class: "relative p-2 vmd:p-3.5", data: {controller: "traffic-map", action: "mouseleave->traffic-map#hide"}) do
        map
        tooltip
      end
    end
  end

  private

  def legend
    div(class: "inline-flex items-center gap-1.5 text-[10.5px] text-voodu-muted", "aria-hidden": "true") do
      plain "Fewer"
      span(class: "inline-flex") do
        STEPS.each { |step| span(class: "w-3.5 h-2", style: "background: var(--voodu-map-#{step})") }
      end
      plain "More"
    end
  end

  def map
    svg(viewBox: "0 0 960 440", class: "block w-full h-auto", role: "img", "aria-label": "Map of requests by country. The list of countries has the numbers.") do |s|
      s.use(href: "#{SHAPES}#land", style: "fill: var(--voodu-map-0); stroke: var(--voodu-surface); stroke-width: 0.6")

      countries.each { |country| shape(s, country) }
    end
  end

  # The selected one goes last: in SVG that is what puts its outline on top.
  def countries = @data.map_countries.sort_by { |country| country[:selected] ? 1 : 0 }

  def shape(svg, country)
    outline = country[:selected] ? "stroke: var(--voodu-text); stroke-width: 1.5" : "stroke: var(--voodu-surface); stroke-width: 0.6"

    svg.use(
      href: "#{SHAPES}##{country[:code]}", class: "cursor-pointer",
      style: "fill: var(--voodu-map-#{country[:level]}); #{outline}",
      data: {
        action: "mousemove->traffic-map#show click->traffic-map#pick",
        name: country[:name], requests: country[:requests], visitors: country[:visitors],
        url: traffic_path(params: @data.toggle(:country, country[:code])), frame: TrafficController::FRAME
      }
    )
  end

  def tooltip
    div(
      hidden: true, data: {traffic_map_target: "tooltip"},
      class: "absolute z-10 pointer-events-none px-2.5 py-1.5 flex flex-col gap-0.5 whitespace-nowrap " \
             "text-[11.5px] border border-voodu-border-2 bg-voodu-surface-2 shadow-lg"
    ) do
      span(class: "font-medium text-voodu-text", data: {traffic_map_target: "name"})
      span(class: "text-voodu-text-2", data: {traffic_map_target: "requests"})
      span(class: "text-voodu-muted", data: {traffic_map_target: "visitors"})
    end
  end
end
