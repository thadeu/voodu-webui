# frozen_string_literal: true

# TrafficController — who asked for what, on every host of the org's servers.
#
# Org-level like Metrics: one host can move between servers, and "who is hitting
# my site" does not depend on which box answers. A member sees the servers they
# were granted, and no addresses (see Permissions#read_traffic_ips).
#
# ## The page is a shell
#
# `index` answers with the heading, the filters and one empty turbo-frame per
# block, and runs no query over the requests. Each frame then asks `block` for
# its own part. A slow list never holds the numbers above it, and a block that
# fails says so in its own place.
class TrafficController < ApplicationController
  FRAME = "traffic"

  # A URL per block, and not one URL with a different Turbo-Frame header: the
  # browser runs simultaneous requests for the SAME address one at a time.
  def block
    name = params[:block].to_s
    return redirect_to(traffic_path(params: {**data.query, **data.logs.query})) if request.headers["Turbo-Frame"].blank?

    render Views::Traffic::Block.new(data: data, name: name), layout: false
  rescue ActiveRecord::ActiveRecordError => e
    Rails.logger.error("[traffic] block #{name} failed: #{e.class}: #{e.message}")

    render Views::Traffic::Block.new(data: data, name: name, failed: true), layout: false
  end

  def index
    if request.headers["Turbo-Frame"] == FRAME
      render Views::Traffic::Frame.new(data: data), layout: false
    else
      render Views::Traffic::Index.new(**dashboard_context, data: data)
    end
  end

  # The autocomplete of the WAF Logs. `log_query` is the rest of the search, so
  # it only offers what still finds something.
  def log_values
    options = data.logs.suggestions(params[:field].to_s, params[:log_value].to_s)

    render json: options.map { |value, label, count| {value: value, label: label, count: count && data.number(count)} }
  end

  private

  def data
    @data ||= TrafficPageData.new(
      all_servers, filter_params,
      waf: waf, show_ips: allowed?(:read_traffic_ips), retention_days: entitlements.retention_days
    )
  end

  # Only for the names of the rules, and only the ones this person may read.
  def waf
    WafPageData.new(current_org, all_servers, manage: allowed?(:manage_waf), show_ips: allowed?(:read_traffic_ips))
  end

  # Read by hand, as in ActivityController: nothing here is assigned to
  # anything, and TrafficPageData checks each value.
  def filter_params
    [:range, :from, :until, :interval, *TrafficLogs::PARAMS, *TrafficPageData::FILTER_LABELS.keys].index_with { |key| params[key] }
  end
end
