# frozen_string_literal: true

# Components::Traffic::SortHeading — the heading of a column that sorts the table.
#
# table — a TableState. address — builds the URL of the table with changes.
class Components::Traffic::SortHeading < Components::Base
  def initialize(table:, column:, text:, address:, frame:, width: nil, right: false)
    @table = table
    @column = column
    @text = text
    @address = address
    @frame = frame
    @width = width
    @right = right
  end

  def view_template
    direction = @table.descending? ? "descending" : "ascending"

    th(scope: "col", "aria-sort": (direction if active?), class: tokens("p-0 font-medium", @width)) do
      a(
        href: @address.call(sort: @table.next_sort(@column)), data: {turbo_frame: @frame},
        class: tokens(
          "group flex items-center gap-1 px-3.5 py-2 no-underline hover:text-voodu-text",
          ("flex-row-reverse" if @right), active? ? "text-voodu-text" : "text-voodu-muted"
        )
      ) do
        span(class: "truncate") { @text }
        arrow
      end
    end
  end

  private

  def active? = @table.sorted_by == @column

  # The place of the arrow is always taken, or a click would move the headings.
  def arrow
    icon = (active? && !@table.descending?) ? Icon::ChevronUpOutline : Icon::ChevronDownOutline

    render icon.new(class: tokens("w-3 h-3 shrink-0", active? ? "text-voodu-accent-2" : "opacity-0 group-hover:opacity-60"), "aria-hidden": "true")
  end
end
