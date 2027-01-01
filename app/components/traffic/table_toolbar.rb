# frozen_string_literal: true

# Components::Traffic::TableToolbar — what stands above a table: the filter bar,
# the order on a phone, and how many rows a page has.
#
# The bar of tags is a form of its own: the menus beside it have text boxes too,
# and with two of them in one form a browser ignores Enter.
class Components::Traffic::TableToolbar < Components::Base
  # table — a TableState. action, base — the URL of the table, and what goes with
  # every request to it. sorts — [[value, label]] for a phone, where the rows are
  # cards with no headings to click. The rest is for the LogFilter.
  def initialize(table:, action:, address:, frame:, sorts:, base: {}, **filter)
    @table = table
    @action = action
    @address = address
    @frame = frame
    @sorts = sorts
    @base = base
    @filter = filter
  end

  def view_template
    div(class: "flex flex-col vmd:flex-row vmd:items-start gap-2") do
      render Components::Traffic::LogFilter.new(table: @table, action: @action, address: @address, frame: @frame, base: @base, **@filter)

      form(
        method: "get", action: @action,
        data: {controller: "auto-submit", action: "change->auto-submit#submit", turbo_frame: @frame}, class: "flex gap-2"
      ) do
        {**@base, log_query: @table.search.presence}.compact.each { |name, value| input(type: "hidden", name: name, value: value) }

        render Components::UI::Select.new(name: "sort", options: sorts, selected: @table.sort, class: "flex-1 vmd:hidden")
        render Components::UI::Select.new(
          name: "rows", options: TableState::ROWS.map { |rows| [rows, "#{rows} rows"] }, selected: @table.rows_per_page,
          class: "w-[110px] shrink-0"
        )
      end
    end
  end

  private

  # An order picked on a wide screen is not lost by a search on a phone.
  def sorts
    return @sorts if @sorts.any? { |value, _| value == @table.sort }

    [*@sorts, [@table.sort, "By #{@table.sorted_by}"]]
  end
end
