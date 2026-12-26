# frozen_string_literal: true

# Components::Traffic::Heading — the title, what it covers, and the range.
class Components::Traffic::Heading < Components::Base
  def initialize(data:)
    @data = data
  end

  def view_template
    render(
      Components::UI::PageHeader.new(title: "Traffic Analytics")
        .with_subtitle { subtitle }
        .with_actions { ranges }
    )
  end

  private

  def subtitle
    p(class: "m-0 mt-1 text-[12.5px] text-voodu-muted") do
      "#{covered} · #{@data.range.label} · updates every 30 seconds"
    end
  end

  def covered
    (@data.servers.size == 1) ? @data.servers.first.name : "All #{@data.servers.size} servers"
  end

  def ranges
    div(role: "group", aria: {label: "Time range"}, class: "inline-flex border border-voodu-border bg-voodu-surface") do
      TrafficPageData::RANGES.each_value { |range| @data.range_allowed?(range) ? choice(range) : locked(range) }
    end
  end

  def choice(range)
    active = range == @data.range

    render Components::Traffic::Link.new(
      query: @data.query(range_key: range.key), "aria-current": ("true" if active),
      class: tokens(
        CELL, active ? "bg-voodu-accent-dim text-voodu-accent-2" : "text-voodu-text-2 hover:bg-voodu-surface-2"
      )
    ) { range.key }
  end

  # Shown and not hidden: a range that is simply missing looks like a bug.
  def locked(range)
    span(
      class: tokens(CELL, "tooltip-end text-voodu-muted-2 cursor-not-allowed gap-1"),
      "aria-disabled": "true", "aria-label": "#{range.key}, available on Pro", data: {tooltip: "Available on Pro"}
    ) do
      render Icon::LockClosedOutline.new(class: "w-3 h-3")
      plain range.key
    end
  end

  CELL = "inline-flex items-center justify-center min-w-11 px-3 h-10 vmd:h-8 font-voodu-mono text-[11.5px] " \
         "font-semibold no-underline border-l first:border-l-0 border-voodu-border transition-colors"
end
