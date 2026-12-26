# frozen_string_literal: true

# Traffic WAF — the rules of an org, and its switch.
#
# This side is the source of the rules: every server gets the whole list that
# concerns it (WafSync) and keeps a copy that works with this console down.
#
# The rule itself is JSON, in the shape the servers read it: a field added to
# the rules must not need a migration here. Only what this side orders and
# selects by is a column.
class CreateWafRules < ActiveRecord::Migration[8.1]
  def change
    create_table :waf_rules, id: :string do |t|
      t.references :org, type: :string, null: false, foreign_key: {on_delete: :cascade}, index: false
      t.integer :position, null: false, default: 0
      t.boolean :enabled, null: false, default: true
      t.json :payload, null: false, default: {}
      t.timestamps
    end

    add_index :waf_rules, [:org_id, :position]

    # {"mode": "off|record|block", "hosts": [where this console was used]}
    add_column :orgs, :waf, :json, null: false, default: {}
  end
end
