# frozen_string_literal: true

# Components::Traffic::KpiGrid — the five numbers. One block and not five: four
# of them come out of the same query.
class Components::Traffic::KpiGrid < Components::Base
  def initialize(data:)
    @data = data
  end

  def view_template
    div(class: "grid grid-cols-2 vmd:grid-cols-5 gap-3 vmd:gap-4") do
      @data.kpis.each_with_index do |kpi, index|
        render Components::Traffic::KpiCard.new(**kpi, wide: index.zero?)
      end
    end
  end
end
