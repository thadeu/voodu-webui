# frozen_string_literal: true

# TrafficSettingsController — Traffic Configurations: what each server records,
# for how long, and how its router reads the visitor.
#
# Nothing here talks to a server. A save writes what somebody wants, and
# TrafficSyncServerJob carries it over: a server that is down does not hold the
# form, and gets the change when it is back. `status` is how the screen follows.
class TrafficSettingsController < ApplicationController
  STATUS_FRAME = "traffic-sync"

  authorize :manage_traffic

  def show = render_page

  def sync_status
    render Views::Traffic::SyncStatus.new(form: form), layout: false
  end

  def update
    saved = form.save(submitted(:settings), submitted(:was))
    return render_page(status: :unprocessable_entity) if saved.nil?

    return back(notice: "Alerts saved.") if form.only_alerts?

    sync(saved)
    back notice: saved.empty? ? "Nothing changed." : "Saved. Sending to #{names(saved)}."
  end

  def retry_sync
    form.servers.each { |server| TrafficSetting.for_update(server).retry! }

    sync(form.servers)
    back notice: "Trying again on #{names(form.servers)}."
  end

  # One address, as somebody asks under the LGPD or the CCPA.
  def forget
    ip = TrafficErasure.normalize(params[:ip])
    return back(alert: "Write one IP address, like 203.0.113.7.") if ip.nil?

    erase(kind: TrafficErasure::IP, ip: ip)
    back notice: "The address is gone from this panel. Deleting it on #{names(form.servers)}."
  end

  def clear
    erase(kind: TrafficErasure::ALL)

    back notice: "The traffic data is gone from this panel. Deleting it on #{names(form.servers)}."
  end

  private

  def form = @form ||= TrafficSettingsForm.new(all_servers, server_key: params[:server].to_s)

  def render_page(status: :ok)
    render Views::Traffic::Settings.new(**dashboard_context, form: form), status: status
  end

  # Read by hand: the form checks every value against its own field.
  def submitted(name)
    values = params[name]

    values.is_a?(ActionController::Parameters) ? values.to_unsafe_h.slice(*TrafficSettingsForm::FIELDS.keys) : {}
  end

  def erase(**erasure)
    form.servers.each { |server| TrafficErasure.ask(server, **erasure) }

    sync(form.servers)
  end

  def sync(servers) = servers.each { |server| TrafficSyncServerJob.perform_later(server.id) }

  def names(servers) = servers.map(&:name).to_sentence

  def back(**flash) = redirect_to(traffic_settings_path(params: {server: form.server_key}.compact), **flash)
end
