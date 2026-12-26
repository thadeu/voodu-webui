# frozen_string_literal: true

# Components::Traffic::BarList — values of one dimension, longest first. Every
# row is a link that filters the page by it, and removes the filter when it is
# already on.
class Components::Traffic::BarList < Components::Base
  def initialize(data:, dimension:, rows:, mono: false)
    @data = data
    @dimension = dimension
    @rows = rows
    @mono = mono
  end

  def view_template
    return nothing if @rows.empty?

    ul(class: "m-0 p-1.5 list-none flex flex-col") do
      @rows.each { |row| li { entry(row) } }
    end
  end

  private

  def nothing
    p(class: "m-0 px-3.5 py-4 text-[12.5px] text-voodu-muted") { "Nothing recorded in this range." }
  end

  def entry(row)
    render Components::Traffic::Link.new(
      query: @data.toggle(@dimension, row.value), "aria-current": ("true" if row.selected),
      class: tokens(
        "relative flex items-center gap-3 px-2 min-h-10 vmd:min-h-8 text-[12.5px] no-underline hover:bg-voodu-hover",
        ("opacity-55" if row.dimmed)
      )
    ) do
      span(
        class: tokens("absolute left-0 inset-y-[3px]", row.selected ? "bg-voodu-accent-dim" : "bg-voodu-surface-3"),
        style: "width: #{(row.width * 100).round(1)}%", "aria-hidden": "true"
      )
      span(class: tokens("relative flex-1 min-w-0 truncate text-voodu-text", @mono && "font-voodu-mono text-[12px]")) { row.label }
      span(class: "relative tabular-nums text-voodu-text-2") { @data.number(row.count) }
      span(class: "relative w-12 text-right tabular-nums text-[11.5px] text-voodu-muted") { @data.percent(row.share) } if row.share
    end
  end
end
