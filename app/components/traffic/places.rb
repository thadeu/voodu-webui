# frozen_string_literal: true

# Components::Traffic::Places — the map and the list of countries. One block:
# they are two readings of the same rows, and must never disagree.
class Components::Traffic::Places < Components::Base
  def initialize(data:)
    @data = data
  end

  def view_template
    div(class: "grid grid-cols-1 xl:grid-cols-3 gap-4") do
      div(class: "xl:col-span-2 min-w-0 [&>section]:h-full") { render Components::Traffic::WorldMap.new(data: @data) }
      div(class: "min-w-0 [&>section]:h-full") { render Components::Traffic::CountryList.new(data: @data) }
    end
  end
end
