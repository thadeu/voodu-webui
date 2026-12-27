# frozen_string_literal: true

# default_org_id — the org a person lands in after sign-in. Pinned from the org
# switcher. Nullified when the org goes away, so a deleted org never traps "/".
class AddDefaultOrgToUsers < ActiveRecord::Migration[8.1]
  def change
    add_reference :users, :default_org, type: :string, foreign_key: {to_table: :orgs, on_delete: :nullify}
  end
end
