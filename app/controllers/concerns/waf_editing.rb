# frozen_string_literal: true

# WafEditing — what every change to the rules ends with: the address this
# console is used from is written down, and each server is told.
module WafEditing
  extend ActiveSupport::Concern

  private

  def waf_servers = @waf_servers ||= all_servers.to_a

  def apply_waf(mode: nil)
    current_org.use_waf!(console_host: request.host, mode: mode)

    sync_waf
  end

  # Every server of the org and not only the affected ones: a rule that left a
  # server has to be taken out there.
  def sync_waf = current_org.servers.each { |server| TrafficSyncServerJob.perform_later(server.id) }

  def waf_data
    @waf_data ||= WafPageData.new(
      current_org, waf_servers, manage: allowed?(:manage_waf), show_ips: allowed?(:read_traffic_ips)
    )
  end

  # A switch inside a block answers with that block alone, so nobody loses their
  # place in the page.
  def back_to_waf(block: nil, **flash)
    return redirect_to(waf_block_path(block: block), status: :see_other) if block && request.headers["Turbo-Frame"].present?

    redirect_to waf_path, status: :see_other, **flash
  end
end
