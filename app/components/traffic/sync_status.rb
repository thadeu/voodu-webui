# frozen_string_literal: true

# Components::Traffic::SyncStatus — one line per server: did it accept what was
# asked here, and what is still missing.
class Components::Traffic::SyncStatus < Components::Base
  # What stops a server from hearing about a change at all.
  SILENT = {
    "waiting" => "Not asked yet.",
    "no_scope" => "Its token has no traffic scope. Create one there with vd pat create --scope=read,actions,traffic.",
    "unsupported" => "Voodu is too old there for Traffic. Update it.",
    "unreachable" => "It does not answer."
  }.freeze

  TONES = {
    ok: "text-voodu-green", busy: "text-voodu-blue", warning: "text-voodu-amber", failed: "text-voodu-red"
  }.freeze

  ICONS = {
    ok: :CheckCircleOutline, busy: :ArrowPathOutline, warning: :ExclamationTriangleOutline, failed: :XCircleOutline
  }.freeze

  def initialize(form:)
    @form = form
  end

  def view_template
    ul(class: "m-0 p-0 list-none border border-voodu-border bg-voodu-surface", "aria-label": "State of each server") do
      @form.servers.each { |server| li(class: "border-b last:border-b-0 border-voodu-border") { server_row(server) } }
    end
  end

  private

  def server_row(server)
    setting = @form.settings.fetch(server.id)
    tone, text = state_of(setting)

    div(class: "flex items-start gap-2.5 px-3.5 py-2.5 text-[12.5px]") do
      span(class: tokens("shrink-0 mt-px", TONES.fetch(tone)), "aria-hidden": "true") { render Icon.const_get(ICONS.fetch(tone)).new(class: "w-4 h-4") }

      div(class: "flex-1 min-w-0 flex flex-col vmd:flex-row vmd:gap-3") do
        span(class: "font-medium text-voodu-text vmd:min-w-[120px]") { server.name }
        span(class: "min-w-0 break-words text-voodu-text-2") { text }
      end

      try_again(server) if tone == :failed
    end
  end

  # The most urgent thing to know, and only that one.
  def state_of(setting)
    silent = SILENT[setting.state]
    due = [("your changes" if setting.wanted.any?), ("a deletion" if deleting?(setting))].compact.to_sentence

    return [:warning, [silent, ("Still to send: #{due}." if due.present?)].compact.join(" ")] if silent
    return [:failed, "Refused: #{setting.push_error}"] if setting.push_error
    return [:busy, "Sending #{due}…"] if due.present?
    return [:warning, "Its router does not answer about Traffic. Update the Caddy plugin there."] if setting.state == "router_outdated"

    [:ok, (setting.state == "off") ? "Up to date. Not collecting." : "Up to date. Collecting."]
  end

  # Confirmed by the server is done for who asked. The last pass here is ours.
  def deleting?(setting) = TrafficErasure.new(setting).pending.any? { |erasure| erasure["server_at"].nil? }

  def try_again(server)
    form(method: "post", action: retry_traffic_settings_path, data: {turbo_frame: "_top"}, class: "shrink-0") do
      input(type: "hidden", name: "authenticity_token", value: form_authenticity_token)
      input(type: "hidden", name: "server", value: server.key)
      button(type: "submit", class: "inline-flex items-center min-h-10 vmd:min-h-0 px-1 text-[12.5px] text-voodu-link hover:underline") { "Try again" }
    end
  end
end
