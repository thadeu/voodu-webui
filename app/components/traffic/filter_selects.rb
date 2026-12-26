# frozen_string_literal: true

# Components::Traffic::FilterSelects — host, country and response.
#
# One form, submitted on change. The filters that have no select ride along as
# hidden inputs, or picking a country would drop the path.
class Components::Traffic::FilterSelects < Components::Base
  NAMES = %i[host country response].freeze

  def initialize(data:)
    @data = data
  end

  def view_template
    form(
      method: "get", action: traffic_path,
      data: {
        controller: "auto-submit", action: "change->auto-submit#submit",
        turbo_frame: TrafficController::FRAME, turbo_action: "advance"
      },
      class: "flex flex-col vmd:flex-row gap-2"
    ) do
      @data.query.except(*NAMES).each { |name, value| input(type: "hidden", name: name, value: value) }

      select_for(:host, "All hosts", @data.host_options.map { |host| [host, host] })
      select_for(:country, "All countries", @data.country_options)
      select_for(:response, "All responses", @data.response_options)

      noscript { button(type: "submit", class: "text-[12px] text-voodu-link") { "Apply" } }
    end
  end

  private

  def select_for(name, all_label, options)
    render Components::UI::Select.new(
      name: name.to_s, options: [["", all_label], *options], selected: @data.filters[name].to_s,
      class: "w-full vmd:w-[200px]"
    )
  end
end
