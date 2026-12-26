# frozen_string_literal: true

# Components::Traffic::FilterBar — the selects (a block of their own: their
# options are a query), and a chip for every filter that came from a click.
class Components::Traffic::FilterBar < Components::Base
  def initialize(data:)
    @data = data
  end

  def view_template
    div(class: "flex flex-col vmd:flex-row vmd:flex-wrap vmd:items-center gap-2") do
      render Components::Traffic::Block.new(name: "filters", data: @data)
      chips
      clear if @data.filtered?
    end

    set_aside if @data.inactive_filters.any?
  end

  private

  def chips
    clicked = @data.filters.except(*Components::Traffic::FilterSelects::NAMES)
    return if clicked.empty?

    div(class: "flex flex-wrap gap-2") do
      clicked.each { |dimension, value| chip(dimension, value) }
    end
  end

  def chip(dimension, value)
    label = "#{TrafficPageData::FILTER_LABELS[dimension]}: #{@data.label_for(dimension, value)}"

    render Components::Traffic::Link.new(
      query: @data.toggle(dimension, value), "aria-label": "Remove filter #{label}",
      class: "inline-flex items-center gap-2 max-w-full px-2.5 h-9 text-[12px] no-underline " \
             "border border-voodu-accent-line bg-voodu-accent-dim text-voodu-accent-2"
    ) do
      span(class: "truncate") { label }
      render Icon::XMarkOutline.new(class: "w-3.5 h-3.5 shrink-0")
    end
  end

  def clear
    render Components::Traffic::Link.new(
      query: @data.query({}),
      class: "inline-flex items-center h-9 px-1 text-[12.5px] text-voodu-link hover:underline"
    ) { "Clear filters" }
  end

  def set_aside
    names = @data.inactive_filters.map { |dimension, value|
      "#{TrafficPageData::FILTER_LABELS[dimension]} (#{@data.label_for(dimension, value)})"
    }

    render Components::UI::Callout.new(tone: :warning) do
      p(class: "m-0 text-[12.5px] leading-relaxed text-voodu-text-2 break-words") do
        "Not applied in this range: #{names.to_sentence}. Past #{@data.request_days} days only totals " \
          "by host, country and response are kept."
      end
    end
  end
end
