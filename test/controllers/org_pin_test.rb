# frozen_string_literal: true

require "test_helper"

# Pinned org — the org a person lands in after sign-in. Without a pin, "/"
# picks the first server by name, which can be an org of another company.
class OrgPinTest < ActionDispatch::IntegrationTest
  fixtures :users, :orgs, :org_memberships, :servers

  test "pin sets the landing org and / goes to it" do
    org = orgs(:voidco)

    patch pin_org_path(org)

    assert_equal org.id, users(:owner).reload.default_org_id

    get root_path

    assert_redirected_to org_root_path(org_id: org.short_id, server_key: nil)
  end

  test "pin on the pinned org removes the pin" do
    org = orgs(:voidco)

    users(:owner).update!(default_org: org)

    patch pin_org_path(org)

    assert_nil users(:owner).reload.default_org_id
  end

  test "an org the person does not belong to can not be pinned" do
    patch pin_org_path(orgs(:globex))

    assert_response :not_found
    assert_nil users(:owner).reload.default_org_id
  end

  test "a pin on an org the person left is ignored" do
    users(:owner).update!(default_org: orgs(:globex))

    get root_path

    refute_equal org_root_path(org_id: orgs(:globex).short_id, server_key: nil), URI(response.location).path
  end
end
