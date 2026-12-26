# frozen_string_literal: true

# Components::Traffic::CountryList — the numbers behind the map. Ten rows, and
# the rest one click away, with no request: they are all in the page already.
class Components::Traffic::CountryList < Components::Base
  SHOWN = 10

  def initialize(data:)
    @data = data
  end

  def view_template
    render Components::UI::SectionCard.new(title: "Countries") do
      list(@data.countries.first(SHOWN))
      rest if hidden_rows.any?
    end
  end

  private

  def hidden_rows = @data.countries.drop(SHOWN)

  def list(rows) = render(Components::Traffic::BarList.new(data: @data, dimension: :country, rows: rows, icon: :FlagOutline))

  def rest
    details(class: "group", id: "traffic-countries") do
      summary(class: "px-3.5 min-h-10 vmd:min-h-8 flex items-center text-[12.5px] text-voodu-link cursor-pointer list-none hover:underline") do
        span(class: "group-open:hidden") { "Show #{hidden_rows.size} more" }
        span(class: "hidden group-open:inline") { "Show fewer" }
      end

      div(class: "max-h-[320px] overflow-y-auto") { list(hidden_rows) }
    end
  end
end
