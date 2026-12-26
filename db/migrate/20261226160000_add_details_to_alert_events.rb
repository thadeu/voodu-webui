# frozen_string_literal: true

# What a traffic alert was about: {"host", "path", "requests"} or, for the WAF,
# {"rule", "country"}. Never an address (see TrafficAlert).
class AddDetailsToAlertEvents < ActiveRecord::Migration[8.1]
  def change
    add_column :alert_events, :details, :json, null: false, default: {}
  end
end
