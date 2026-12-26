# frozen_string_literal: true

# One row per server: what the operator wants from its traffic plane (payload)
# and what the server last answered (status).
#
# Both are JSON because both are documents that travel whole: the payload is
# the body of the PUT, the status is the body of the GET. A column per option
# would need a migration here for each option added to the controller.
class CreateTrafficSettings < ActiveRecord::Migration[8.1]
  def change
    create_table :traffic_settings do |t|
      t.references :server, null: false, foreign_key: {on_delete: :cascade}, index: {unique: true}
      t.json :payload, null: false, default: {}
      t.json :status, null: false, default: {}
      t.timestamps
    end
  end
end
