# frozen_string_literal: true

# Components::Traffic::DeleteData — one address, or everything, on the servers
# picked at the top of the page.
class Components::Traffic::DeleteData < Components::Base
  def initialize(form:)
    @form = form
  end

  def view_template
    render Components::UI::SectionCard.new(title: "Delete traffic data") do
      p(class: "m-0 px-3.5 pt-3 text-[12.5px] leading-relaxed text-voodu-muted") do
        "For a deletion request under the LGPD or the CCPA, delete one IP. Or delete everything. " \
          "It is deleted here at once, and on #{names} as soon as each one answers."
      end

      div(class: "flex flex-col vmd:flex-row vmd:items-end justify-between gap-4 px-3.5 py-3.5") do
        one_address
        everything
      end
    end
  end

  private

  def names = @form.servers.map(&:name).to_sentence

  def one_address
    form(
      method: "post", action: forget_traffic_path, class: "flex flex-col vmd:flex-row vmd:items-end gap-2",
      data: {
        turbo_confirm: "Delete this address from every request on #{names}? The requests stay in the totals, with nobody attached.",
        turbo_confirm_theme: "danger"
      }
    ) do
      hidden_fields
      label(class: "flex flex-col gap-1.5") do
        span(class: "text-[12px] text-voodu-text-2") { "IP address" }
        input(type: "text", name: "ip", required: true, autocomplete: "off", placeholder: "203.0.113.7", class: tokens(input_classes, "vmd:w-[260px] font-voodu-mono text-[12.5px]"))
      end
      render(Components::UI::Button.new(type: :submit, variant: :danger, class: "h-10 vmd:h-9")) { "Delete one IP" }
    end
  end

  def everything
    form(
      method: "post", action: clear_traffic_path,
      data: {
        turbo_confirm: "Delete every request and every total of #{names}? This cannot be undone. New requests keep being recorded.",
        turbo_confirm_theme: "danger"
      }
    ) do
      input(type: "hidden", name: "_method", value: "delete")
      hidden_fields
      render(Components::UI::Button.new(type: :submit, variant: :danger, class: "w-full vmd:w-auto h-10 vmd:h-9")) { "Delete everything" }
    end
  end

  def hidden_fields
    input(type: "hidden", name: "authenticity_token", value: form_authenticity_token)
    input(type: "hidden", name: "server", value: @form.server_key) if @form.server_key
  end
end
