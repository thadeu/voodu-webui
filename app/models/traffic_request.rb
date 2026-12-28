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

  # What the firewall did with a request, as one of four. Recorded ones reached
  # the app too: a rule matched and only wrote it down. "passed" is everything
  # else, also what a rule of the org allowed first.
  WAF_RESULTS = %w[block slow_down record passed].freeze

  # Word for word the condition of idx_traffic_requests_waf, or SQLite reads the
  # whole range to find the few requests a rule matched.
  WAF_MATCHED = "waf IS NOT NULL OR waf_seen IS NOT NULL"

  WAF_SQL = <<~SQL.squish.freeze
    CASE WHEN waf IN ('block', 'slow_down') THEN waf WHEN waf = 'allow' THEN 'passed'
    WHEN #{WAF_MATCHED} THEN 'record' ELSE 'passed' END
  SQL

  # The rule a request is shown with: the one that decided, or the first that
  # only recorded (",id,id").
  RULE_SQL = "COALESCE(waf_rule, substr(waf_seen, 2, instr(substr(waf_seen, 2) || ',', ',') - 1))"

  scope :waf_matched, -> { where(WAF_MATCHED) }

  # The newest second this server has here: where the poller continues from.
  def self.last_ts_for(server)
    where(server_id: server_id_of(server)).maximum(:ts_epoch) || 0
  end

  scope :with_response, ->(response) {
    family = response.to_s[/\A([2-5])xx\z/, 1]&.to_i

    family ? where(status: (family * 100)..(family * 100 + 99)) : where.not(status: 200..599)
  }

  # WAF_SQL for a request that is already here.
  def waf_result
    return waf if waf.in?(%w[block slow_down])
    return "passed" if waf == "allow" || (waf.nil? && waf_seen.nil?)

    "record"
  end

  scope :with_ip, -> { where.not(ip: nil) }

  def self.forget_ips = update_all("payload = json_remove(payload, '$.ip')")

  # The visitor hash too: with the day's salt it still leads to the address.
  def self.forget_people = update_all("payload = json_remove(payload, '$.ip', '$.visitor')")
end
