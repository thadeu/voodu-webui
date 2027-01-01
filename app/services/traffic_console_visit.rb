# frozen_string_literal: true

# TrafficConsoleVisit — tells the use of this console from a visit to a site.
#
# The console often runs behind a server it watches, and its open pages ask
# again every few seconds: without this, whoever looks at the traffic is the
# biggest visitor in it.
#
# The path decides and not the address, which changes and is shared by a whole
# office. Every signed-in page starts with the id of an org, and a scanner has
# no way to know one. So /sign-in and /.env on the same host still count.
class TrafficConsoleVisit
  # What an open page asks for besides itself.
  HELPERS = %w[cable command_palette.json].freeze

  ORG_ID = /\A[a-zA-Z0-9]{8}\z/

  def initialize(org)
    @hosts = org.console_hosts.to_set
    @orgs = Hash.new { |known, id| known[id] = Org.exists?(short_id: id) }
  end

  def include?(record)
    return false unless @hosts.include?(record["host"])

    first = record["path"].to_s.split("/")[1].to_s

    HELPERS.include?(first) || (first.match?(ORG_ID) && @orgs[first])
  end
end
