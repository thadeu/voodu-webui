# frozen_string_literal: true

# Traffic warehouse — who asked for what, on every host the servers answer.
#
# Three tables, because the screen asks three questions of very different size:
#
#   traffic_requests  one row per request, seven days. Every filter works here.
#   traffic_hourly    totals per hour, host, country and response, thirty days.
#   traffic_daily     unique visitors of each day. A visitor id changes every
#                     day on purpose (the salt is thrown away), so uniques of
#                     two hours cannot be added and uniques of two days can.
#
# The totals are always RECOMPUTED from traffic_requests, never added to: the
# poller may deliver the same window twice, and adding would count it twice.
#
# ## JSON first
#
# `payload` is the controller's line as it came. Everything the screen filters
# by is a generated column over it, so a field added to the controller reaches
# the warehouse without rewriting rows.
#
# ## The indexes
#
# idx_traffic_requests_filter leads with server and time and then carries every
# column the screen groups by. Wide on purpose: a page asks a dozen questions of
# the same week, and answering them from the index skips parsing the JSON of
# each row a dozen times.
#
# idx_traffic_requests_ip holds only the rows that still have an address: the
# sweep that deletes them reads a day of rows instead of a week, and an empty
# index is the proof that nothing was left behind.
class CreateTrafficTables < ActiveRecord::Migration[8.1]
  def change
    create_table :traffic_requests do |t|
      t.integer :server_id, null: false
      t.string :request_id, null: false
      t.string :ts_iso, null: false
      t.text :payload, null: false

      t.virtual :ts_epoch, type: :integer,
        as: "CAST(strftime('%s', ts_iso) AS INTEGER)",
        stored: true

      %w[host path ip visitor country browser os device waf waf_rule waf_seen].each do |field|
        t.virtual field, type: :string, as: "json_extract(payload, '$.#{field}')"
      end

      # Not "method": a column of that name would hide Object#method on every row.
      t.virtual :http_method, type: :string, as: "json_extract(payload, '$.method')"

      %w[status bytes ms].each do |field|
        t.virtual field, type: :integer, as: "json_extract(payload, '$.#{field}')"
      end
    end

    add_index :traffic_requests, [:server_id, :request_id],
      unique: true, name: "idx_traffic_requests_identity"

    add_index :traffic_requests, [
      :server_id, :ts_epoch, :host, :country, :status, :path, :ip, :visitor, :browser, :os, :device, :bytes
    ], name: "idx_traffic_requests_filter"

    add_index :traffic_requests, [:ts_epoch, :ip],
      where: "ip IS NOT NULL", name: "idx_traffic_requests_ip"

    add_index :traffic_requests, [:server_id, :ts_epoch, :waf, :waf_rule, :waf_seen],
      where: "waf IS NOT NULL OR waf_seen IS NOT NULL", name: "idx_traffic_requests_waf"

    create_table :traffic_hourly do |t|
      t.integer :server_id, null: false
      t.integer :ts_epoch, null: false
      t.text :payload, null: false

      %w[host country response].each do |field|
        t.virtual field, type: :string, as: "json_extract(payload, '$.#{field}')"
      end

      %w[requests bytes].each do |field|
        t.virtual field, type: :integer, as: "json_extract(payload, '$.#{field}')"
      end
    end

    add_index :traffic_hourly, [:server_id, :ts_epoch, :host, :country, :response, :requests, :bytes],
      name: "idx_traffic_hourly_filter"

    # In traffic_daily a NULL host, country or response means "any": uniques
    # cannot be added across them, so each combination the bar can ask for is a
    # row of its own.
    create_table :traffic_daily do |t|
      t.integer :server_id, null: false
      t.integer :ts_epoch, null: false
      t.text :payload, null: false

      %w[host country response].each do |field|
        t.virtual field, type: :string, as: "json_extract(payload, '$.#{field}')"
      end

      t.virtual :visitors, type: :integer, as: "json_extract(payload, '$.visitors')"
    end

    add_index :traffic_daily, [:server_id, :ts_epoch, :host, :country, :response, :visitors],
      name: "idx_traffic_daily_filter"
  end
end
