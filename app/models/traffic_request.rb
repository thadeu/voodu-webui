# frozen_string_literal: true

# TrafficRequest — one request a server answered, for as long as the operator
# keeps requests (seven days by default).
#
# `ip` is the only personal field and it leaves first: `forget_ips` cuts it out
# of the payload while the rest of the request stays. See TrafficSweep.
class TrafficRequest < TrafficRecord
  include PayloadParsable

  # The status as a family, computed in SQL so a filter and a total can never
  # disagree about where a 304 belongs.
  RESPONSE_SQL = <<~SQL.squish.freeze
    CASE WHEN status BETWEEN 200 AND 599 THEN (status / 100) || 'xx' ELSE '#{OTHER_RESPONSE}' END
  SQL

  # The newest second this server has here: where the poller continues from.
  def self.last_ts_for(server)
    where(server_id: server_id_of(server)).maximum(:ts_epoch) || 0
  end

  scope :with_response, ->(response) {
    family = response.to_s[/\A([2-5])xx\z/, 1]&.to_i

    family ? where(status: (family * 100)..(family * 100 + 99)) : where.not(status: 200..599)
  }

  scope :with_ip, -> { where.not(ip: nil) }

  def self.forget_ips = update_all("payload = json_remove(payload, '$.ip')")

  # The visitor hash too: with the day's salt it still leads to the address.
  def self.forget_people = update_all("payload = json_remove(payload, '$.ip', '$.visitor')")
end
