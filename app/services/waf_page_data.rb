# frozen_string_literal: true

# WafPageData — everything Traffic WAF draws: the rules of the org, what they
# did in the last 24 hours, and where they are.
#
# Rules live in this console and matches come from the warehouse, so the screen
# opens with every server down.
#
# ## Who sees what
#
# Everybody reads the rules, because "why did my deploy hook get a 403" is a
# question of the person who runs one server. Without `manage` a rule is there
# only when it concerns a server or a host this person can see, and without
# `show_ips` no address leaves this object.
class WafPageData
  include ActiveSupport::NumberHelper

  WINDOW = 24.hours
  LATEST = 10

  # How long a rule should only record before somebody decides.
  TRIAL = 24.hours

  MODES = {
    "off" => ["Off", "No rule is checked. Every request goes to your apps."],
    "record" => ["Recording only", "Rules are checked and nothing is blocked. The matches show what would happen."],
    "block" => ["Blocking", "Rules do what they say. The ones on trial only record."]
  }.freeze

  RESULTS = {
    "block" => "Blocked", "slow_down" => "Slowed down", "record" => "Recorded", "allow" => "Allowed"
  }.freeze

  Match = Data.define(:at, :country, :ip, :host, :path, :rule, :result)

  attr_reader :org, :servers, :now

  def initialize(org, servers, manage: false, show_ips: false, now: Time.current)
    @org = org
    @servers = servers
    @manage = manage
    @show_ips = show_ips
    @now = now
  end

  def manage? = @manage

  def show_ips? = @show_ips

  def mode = WafDocument.mode_of(org)

  # ── Rules ──

  def rules = @rules ||= visible.reject(&:protection)

  # [definition, rule or nil]
  def protections = WafProtection::ALL.values.map { |definition| [definition, visible.find { |rule| rule.protection == definition.key }] }

  # Requests a rule matched, whatever came of it. nil when nobody can say.
  def matches_of(rule)
    return trial_limit(rule) if rule.trial? && rule.action == "slow_down"

    counts.sum { |(_, decided, seen), count| (decided == rule.id || ids(seen).include?(rule.id)) ? count : 0 }
  end

  def trial_over?(rule) = rule.trial? && rule.trial_since <= now - TRIAL

  # [what to know about a rule besides what it does, whether it asks for
  # somebody], or nil.
  def note_of(rule)
    return ["Ended", false] if rule.expired?(now: now)
    return [inactive[rule.id].upcase_first, true] if inactive.key?(rule.id)
    return ["Ready to decide", true] if trial_over?(rule)

    ["Ends #{WebTime.strftime(rule.expires_at, "%b %-d, %H:%M")}", false] if rule.expires_at
  end

  def where(rule)
    hosts = rule.hosts.any? ? rule.hosts.to_sentence : "All hosts"
    return hosts if rule.server_ids.empty?

    names = servers.select { |server| rule.for_server?(server) }.map(&:name)

    names.empty? ? "A server that was removed" : "#{hosts} on #{names.to_sentence}"
  end

  def summary(rule)
    text = rule.conditions.map { |condition| condition.to_s(hide_ips: !show_ips?) }.join(" and ")

    [text.presence || "Every request", limit_text(rule)].compact.join(", ")
  end

  # ── The last 24 hours ──

  def stats
    blocked = result_count("block")

    [
      ["Blocked", blocked, "#{MetricFormat.percent(total.zero? ? 0 : blocked * 100.0 / total)} of requests, last 24h"],
      ["Slowed down", result_count("slow_down"), "Answered 429, last 24h"],
      ["Only recorded", counts.sum { |(result, _, seen), count| only_recorded?(result, seen) ? count : 0 }, "Matched, not blocked"],
      ["Allowed first", result_count("allow"), "By a rule of yours"]
    ]
  end

  def latest
    @latest ||= matches.order(ts_epoch: :desc, id: :desc).limit(LATEST).map do |request|
      Match.new(
        at: Time.at(request.ts_epoch), country: request.country, ip: (request.ip if show_ips?), host: request.host,
        path: request.path, rule: rule_name(request),
        result: RESULTS.fetch(request.waf, "Recorded")
      )
    end
  end

  # The rule that decided, or the first one that only recorded. nil when no rule
  # matched.
  def rule_name(request)
    id = request.waf_rule || ids(request.waf_seen).first

    names.fetch(id, "A rule that was removed") if id
  end

  # {id => name} of the rules this person may read.
  def rule_names = names

  # No server records requests: rules work and nobody counts what they do.
  def counting? = servers.any? { |server| TrafficSetting.of(server).options["enabled"] }

  def number(count) = count ? number_to_delimited(count.to_i) : "–"

  # ── The servers ──

  def syncs = @syncs ||= servers.map { |server| [server, WafSync.new(TrafficSetting.of(server), now: now)] }

  # Reasons a server gave for leaving a rule out, by rule.
  def inactive = @inactive ||= syncs.map { |_, sync| sync.inactive }.reduce({}, :merge)

  private

  def visible = @visible ||= org.waf_rules.select { |rule| manage? || concerns?(rule) }

  def concerns?(rule)
    servers.any? { |server| rule.for_server?(server) } && rule.concerns_hosts?(known_hosts)
  end

  def known_hosts = @known_hosts ||= TrafficHour.for_servers(servers).distinct.pluck(:host)

  def names = @names ||= visible.to_h { |rule| [rule.id, rule.name] }

  def limit_text(rule)
    return unless rule.action == "slow_down"

    "more than #{number(rule.limit["requests"])} per #{WafRule::WINDOWS.fetch(rule.limit["window_seconds"])} from one IP"
  end

  # The server cannot count for a limit that is not running, so this side does.
  def trial_limit(rule)
    test = WafTest.new(rule, servers, now: now)

    test.matched if test.possible?
  end

  def recent = TrafficRequest.for_servers(servers).between(now - WINDOW, now + 1)

  def matches = recent.waf_matched

  # {[result, rule, seen] => requests}
  def counts = @counts ||= matches.group(:waf, :waf_rule, :waf_seen).count

  def total = @total ||= recent.count

  def result_count(result) = counts.sum { |(found, _, _), count| (found == result) ? count : 0 }

  def only_recorded?(result, seen) = result == "record" || (seen.present? && !result.in?(%w[block slow_down]))

  def ids(seen) = seen.to_s.split(",").compact_blank
end
