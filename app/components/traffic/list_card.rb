# frozen_string_literal: true

# Components::Traffic::ListCard — the top values of one dimension.
class Components::Traffic::ListCard < Components::Base
  MONO = %i[path ip].freeze

  def initialize(data:, dimension:)
    @data = data
    @dimension = dimension
  end

  def view_template
    render Components::UI::SectionCard.new(title: TrafficPageData::LISTS.fetch(@dimension)) do
      render Components::Traffic::BarList.new(
        data: @data, dimension: @dimension, rows: @data.list(@dimension), mono: MONO.include?(@dimension)
      )

      note if @dimension == :ip
    end
  end

  private

  def note
    p(class: "m-0 px-3.5 pb-3 text-[11.5px] text-voodu-muted") { "Last #{@data.ip_hours} hours. Older addresses are deleted." }
  end
end
