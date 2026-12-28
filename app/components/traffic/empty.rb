# frozen_string_literal: true

# Components::Traffic::Empty — what a block shows when it has nothing to show.
#
# It says which of the two it is: no request at all in this range, or none that
# matches the filters. The second has a way out, so it offers it.
class Components::Traffic::Empty < Components::Base
  def initialize(data:, icon:, title: nil, height: "min-h-[150px]")
    @data = data
    @icon = icon
    @title = title
    @height = height
  end

  def view_template
    div(class: tokens("flex flex-col items-center justify-center gap-1.5 px-4 py-6 text-center", @height)) do
      render Icon.const_get(@icon).new(class: "w-5 h-5 text-voodu-muted-2", "aria-hidden": "true")
      p(class: "m-0 text-[13px] text-voodu-text-2") { @title || message }
      clear if @data.filtered?
    end
  end

  private

  def message
    return "No requests match these filters" if @data.filtered?

    @data.window.custom? ? "No requests in this range" : "No requests in the #{@data.window.label}"
  end

  def clear
    render Components::Traffic::Link.new(
      query: @data.query({}), class: "inline-flex items-center min-h-10 vmd:min-h-0 text-[12.5px] text-voodu-link no-underline hover:underline"
    ) { "Clear filters" }
  end
end
