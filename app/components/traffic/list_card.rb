# frozen_string_literal: true

# Components::Traffic::ListCard — the top values of one dimension.
class Components::Traffic::ListCard < Components::Base
  MONO = %i[path ip].freeze

  ICONS = {
    path: :LinkOutline, ip: :MapPinOutline, browser: :GlobeAltOutline, os: :CpuChipOutline, device: :DevicePhoneMobileOutline
  }.freeze

  def initialize(data:, dimension:)
    @data = data
    @dimension = dimension
  end

  def view_template
    render Components::UI::SectionCard.new(title: TrafficPageData::LISTS.fetch(@dimension)) do
      render Components::Traffic::BarList.new(
        data: @data, dimension: @dimension, rows: rows, mono: MONO.include?(@dimension), icon: ICONS.fetch(@dimension)
      )

      note if @dimension == :ip && rows.any?
    end
  end

  private

  def rows = @data.list(@dimension)

  def note
    p(class: "m-0 px-3.5 pb-3 text-[11.5px] text-voodu-muted") { "Last #{@data.ip_hours} hours. Older addresses are deleted." }
  end
end
