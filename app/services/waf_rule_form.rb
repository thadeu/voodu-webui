# frozen_string_literal: true

# WafRuleForm — a rule between the page and the database: what was typed
# becomes a payload, and a payload becomes what the fields show.
class WafRuleForm
  ENDS = {"never" => nil, "1h" => 1.hour, "24h" => 24.hours, "7d" => 7.days}.freeze
  ENDS_LABELS = {"never" => "Never", "1h" => "In 1 hour", "24h" => "In 24 hours", "7d" => "In 7 days"}.freeze
  KEEP = "keep"

  DEFAULT_LIMIT = {"requests" => 60, "window_seconds" => 60}.freeze

  attr_reader :rule, :servers

  # From the filters of Traffic Analytics: what somebody was looking at is
  # usually what they want a rule about.
  def self.from_filters(org, servers, filters)
    conditions = [
      (["path", "starts_with", filters[:path].sub(%r{:id.*\z}, "")] if filters[:path].present?),
      (["ip", "is", filters[:ip]] if filters[:ip].present?),
      (["country", "is", filters[:country]] if Country.known?(filters[:country])),
      (["browser", "contains", agent_word(filters[:browser])] if agent_word(filters[:browser]))
    ].compact

    rule = WafRule.new(org: org, payload: {
      "action" => "block", "hosts" => [filters[:host]].compact_blank,
      "when" => conditions.map { |field, op, value| {"field" => field, "op" => op, "values" => [value]} }
    })

    new(rule, servers, ends: filters[:ip].present? ? "7d" : "never")
  end

  # A word of the User-Agent that finds this program and nobody else. The
  # browsers people use have none: Chrome also says Safari.
  def self.agent_word(browser)
    words = WafCondition::AGENTS[browser]
    return browser.presence if words.nil?

    words.delete_suffix("/") unless words.include?("Mozilla")
  end

  def initialize(rule, servers, ends: nil)
    @rule = rule
    @servers = servers
    @ends = ends
  end

  # Lays the submitted fields over the rule. Nothing is saved here.
  def assign(params, now: Time.current)
    @ends = params[:ends].to_s

    rule.payload = {
      "name" => params[:name].to_s.strip, "action" => params[:action_name].to_s, "when" => conditions_from(params[:when]),
      "limit" => limit_from(params), "expires_at" => expires_at_from(@ends, now), "trial_since" => rule.rule_trial_since,
      "protection" => rule.protection, "servers" => server_ids_from(params[:servers]), "hosts" => names_from(params[:hosts])
    }

    self
  end

  # "Only through Cloudflare" asks for its hosts and nothing else. Another host
  # is another question, so it goes back to recording.
  def assign_hosts(hosts)
    rule.payload = rule.payload.merge("hosts" => names_from(hosts))

    self
  end

  # A rule that does nothing to anybody has nothing to try out.
  def save(trial:, now: Time.current)
    since = rule.rule_trial_since || now.utc.iso8601 if trial && rule.action.in?(WafRule::TRIABLE)
    rule.payload = rule.payload.merge("trial_since" => since)

    rule.save
  end

  def conditions = rule.conditions.presence || [WafCondition.new(field: "path", op: "starts_with", values: [])]

  def text_of(condition)
    values = condition.values
    values = values.map { |code| Country.known?(code) ? Country.name_of(code) : code } if condition.field == "country" && condition.listed?

    values.join(", ")
  end

  # The fields with a closed list are picked, and the others are typed.
  PICKED = {
    "country" => -> { Country.options },
    "method" => -> { WafCondition::METHODS.map { |verb| [verb, verb] } }
  }.freeze

  def self.picked?(condition) = PICKED.key?(condition.field) && condition.listed?

  # [value, label] pairs with the ones in use on top, where they can be found
  # and taken out. One that is not on the list stays: it is in the rule.
  def self.picks(field, values = [])
    options = PICKED.fetch(field).call.to_a
    known = options.map(&:first)

    [*(values - known).map { |value| [value, value] }, *options].partition { |value, _| values.include?(value) }.flatten(1)
  end

  def limit = rule.limit || DEFAULT_LIMIT

  # ── Where ──

  # Servers and hosts narrow each other: both have to be right.
  def server_choices
    known = servers.map { |server| {value: server.id, label: server.name} }
    gone = (rule.server_ids - servers.map(&:id)).map { |id| {value: id, label: "A server that was removed"} }

    known + gone
  end

  # A rule of a server that was removed must not become one for all of them
  # because nobody could see the choice.
  def asks_servers? = server_choices.many? || rule.server_ids.any?

  # Hosts by name, for who has to point at each one.
  def hosts = @hosts ||= [*seen_hosts, *rule.hosts].uniq.reject { |name| WafHost.wildcard?(name) }.sort

  # The ones in use on top, then the domains that cover several hosts.
  def host_choices
    wildcards = WafHost.wildcards(seen_hosts)
    names = [*rule.hosts, *wildcards.keys, *hosts].uniq

    names.map { |name| {value: name, label: name, hint: ("#{wildcards[name]} hosts" if wildcards[name])} }
  end

  # ── Until when ──

  def ends = @ends.presence || (rule.expires_at ? KEEP : "never")

  def ends_options
    options = ENDS_LABELS.map(&:itself)
    options.unshift([KEEP, "On #{WebTime.strftime(rule.expires_at, "%b %-d, %H:%M")}"]) if rule.expires_at && rule.persisted?

    options
  end

  private

  def conditions_from(rows)
    rows = rows.respond_to?(:values) ? rows.values : []

    rows.first(WafRule::MAX_CONDITIONS + 1).filter_map do |row|
      next unless row.respond_to?(:values_at)

      field, op, text = row.values_at(:field, :op, :text).map(&:to_s)
      text = Array(row[:picks]).join(",") if PICKED.key?(field) && row[:picks] && WafCondition.base_of(op) == "is"
      next if text.blank?

      WafCondition.parse(field: field, op: op, text: text).to_h
    end
  end

  def limit_from(params)
    return unless params[:action_name] == "slow_down"

    {"requests" => params[:limit_requests].to_i, "window_seconds" => params[:limit_window].to_i}
  end

  def seen_hosts
    @seen_hosts ||= TrafficHour.for_servers(servers).distinct.pluck(:host).without("other").select { |host| WafHost.valid?(host) }
  end

  def names_from(values) = Array(values).grep(String).map(&:strip).compact_blank.uniq

  # Only servers of this org, or the ones the rule already had.
  def server_ids_from(values)
    picked = names_from(values)

    (servers.map(&:id) | rule.server_ids).select { |id| picked.include?(id.to_s) }
  end

  def expires_at_from(ends, now)
    return rule.rule_expires_at if ends == KEEP

    (now + ENDS[ends]).utc.iso8601 if ENDS[ends]
  end
end
