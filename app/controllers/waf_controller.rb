# frozen_string_literal: true

# WafController — Traffic WAF: the mode, the ready-made protections, and what
# the rules did. WafRulesController edits the rules themselves.
#
# The page is a shell like Traffic Analytics: each block is a frame that asks
# for its own part.
class WafController < ApplicationController
  include WafEditing

  STATUS_FRAME = "waf-sync"

  authorize :manage_waf, only: [:update, :retry_sync, :turn_on, :protection]

  def index = render(Views::Waf::Index.new(**dashboard_context, data: waf_data, table: rules_state))

  def block
    name = params[:block]
    return redirect_to(waf_path(params: (name == "rules") ? rules_state : {})) if request.headers["Turbo-Frame"].blank?

    options = (name == "rules") ? {list: WafRuleList.new(waf_data, params), tab: Components::Waf::RulesCard.tab_of(params)} : {}

    render Views::Waf::Block.new(data: waf_data, name: name, **options), layout: false
  rescue ActiveRecord::ActiveRecordError => e
    Rails.logger.error("[waf] block #{name} failed: #{e.class}: #{e.message}")

    render Views::Waf::Block.new(data: waf_data, name: name, failed: true), layout: false
  end

  # The menu of the filter: what a field can be among the rules the rest of the
  # filter still finds.
  def rule_values
    options = WafRuleList.new(waf_data, params).suggestions(params[:field].to_s, params[:log_value].to_s)

    render json: options.map { |value, label, count| {value: value, label: label, count: count} }
  end

  def sync_status = render(Views::Waf::Status.new(data: waf_data), layout: false)

  def update
    mode = params[:mode].presence_in(WafDocument::MODES)
    return redirect_to(waf_path, alert: "Pick one of the three modes.") if mode.nil?

    apply_waf(mode: mode)
    back_to_waf notice: WafPageData::MODES.fetch(mode).join(": ")
  end

  # Also "Send ours", when another console wrote on a server.
  def retry_sync
    chosen_servers.each { |server| WafSync.new(TrafficSetting.for_update(server)).retry! }

    sync_waf
    back_to_waf notice: "Sending the rules to #{chosen_servers.map(&:name).to_sentence}."
  end

  # Undoes `vd waf off`.
  def turn_on
    chosen_servers.each { |server| TrafficSetting.for_update(server).turn_waf_on! }

    sync_waf
    back_to_waf notice: "Turning the WAF on again on #{chosen_servers.map(&:name).to_sentence}."
  end

  def protection
    key = WafProtection.find(params[:key])&.key
    return head(:not_found) if key.nil?

    if params[:enabled] == "1"
      WafProtection.turn_on!(current_org, key)
    else
      WafProtection.rule_for(current_org, key)&.update!(enabled: false)
    end

    apply_waf
    back_to_waf tab: "protections", frame: true
  end

  private

  def chosen_servers = @chosen_servers ||= waf_servers.select { |server| server.key == params[:server] }
end
