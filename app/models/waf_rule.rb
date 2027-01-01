# frozen_string_literal: true

# WafRule — one rule of Traffic WAF, or one ready-made protection.
#
#   payload  name        what the person called it
#            when        [{"field", "op", "values"}], all of them must be true
#            servers     ids of the servers it is for, none means all
#            hosts       names of the sites it is for, or wildcards (WafHost),
#                        none means all
#            action      allow | block | record | slow_down
#            limit       {"requests", "window_seconds"}, for slow_down
#            expires_at  ISO 8601, or nothing
#            trial_since set while the rule only records (see below)
#            protection  key of the WafProtection it came from, if any
#
# ## On trial
#
# A rule that blocks is saved with what it will do, and `trial_since` says that
# for now it only records. Turning it on for real is one click, and the rule
# never has to be written twice.
class WafRule < ApplicationRecord
  include HasUuidV7

  ACTIONS = %w[allow block record slow_down].freeze

  # Actions that can hurt a real visitor, so they can be tried first.
  TRIABLE = %w[block slow_down].freeze

  # The servers accept 200 in all. The rest is room for the protections.
  MAX_PER_ORG = 180
  MAX_CONDITIONS = 10

  WINDOWS = {60 => "minute", 600 => "10 minutes", 3600 => "hour"}.freeze

  FIELDS = %w[name when servers hosts action limit expires_at trial_since protection].freeze

  belongs_to :org, inverse_of: :waf_rules

  store_accessor :payload, *(FIELDS - %w[when]), prefix: :rule

  scope :own, -> { all.reject(&:protection) }

  normalizes :payload, with: ->(payload) { payload.to_h.stringify_keys.slice(*FIELDS).compact_blank }

  validate :payload_makes_sense

  before_create { self.position = org.waf_rules.maximum(:position).to_i + 1 }

  def name = rule_name.to_s

  def action = rule_action

  def protection = rule_protection

  def hosts = Array(rule_hosts)

  def server_ids = Array(rule_servers)

  def limit = rule_limit

  # Most ready-made protections keep their conditions in WafProtection, so a
  # better list needs no change here.
  def conditions
    @conditions ||= Array(editable? ? payload["when"] : definition.conditions).map { |condition| WafCondition.from(condition) }
  end

  def editable? = definition.nil? || definition.editable?

  # Refuses what did not come through Cloudflare, so it can take a whole site
  # down (see WafCloudflareProof).
  def only_cloudflare? = definition&.setup == :hosts

  def payload=(value)
    @conditions = nil
    super
  end

  def expires_at = rule_expires_at.present? ? Time.iso8601(rule_expires_at) : nil

  def expired?(now: Time.current) = expires_at.present? && expires_at <= now

  def trial? = rule_trial_since.present?

  def trial_since = trial? ? Time.iso8601(rule_trial_since) : nil

  # What a server does with it right now.
  def effective_action = trial? ? "record" : action

  def for_server?(server) = server_ids.empty? || server_ids.include?(server.id)

  def for_host?(host) = hosts.empty? || hosts.any? { |name| WafHost.match?(name, host) }

  # Whether a request to one of these hosts could match, with the conditions
  # about the host counted too.
  def concerns_hosts?(known)
    about_host = conditions.select { |condition| condition.field == "host" }
    return true if hosts.empty? && about_host.empty?

    known.any? { |host| for_host?(host) && about_host.all? { |condition| condition.match?(host) } }
  end

  # The version of the rules that a server must read to run it.
  def schema = [(hosts.any? { |name| WafHost.wildcard?(name) }) ? 2 : 1, *conditions.map(&:schema)].max

  # From recording to doing, in one step.
  def enforce! = update!(payload: payload.except("trial_since"))

  def start_label = (action == "slow_down") ? "Start slowing down" : "Start blocking"

  def start_warning
    return "From now on, who passes the limit of #{name} is told to wait." if action == "slow_down"

    "Requests that match #{name} are refused from now on."
  end

  def try_out!(now: Time.current) = update!(payload: payload.merge("trial_since" => now.utc.iso8601))

  private

  def definition = WafProtection.find(protection)

  def payload_makes_sense
    errors.add(:name, "is needed") if name.blank?
    errors.add(:name, "takes up to 80 characters") if name.length > 80
    errors.add(:action, "is not one of the options") unless ACTIONS.include?(action)

    hosts_make_sense
    conditions_make_sense
    limit_makes_sense if action == "slow_down"
  end

  def hosts_make_sense
    wrong = hosts.find { |name| !WafHost.valid?(name) }

    errors.add(:hosts, "have #{wrong.truncate(60).inspect}, which is not a host") if wrong
    return unless only_cloudflare?

    errors.add(:hosts, "are needed: pick the ones that are behind Cloudflare") if hosts.empty?
    errors.add(:hosts, "are needed one by one, because each one is checked") if hosts.any? { |name| WafHost.wildcard?(name) }
  end

  # A rule with no condition matches every request: right for a limit, and an
  # accident for anything else.
  def conditions_make_sense
    errors.add(:when, "needs a condition") if conditions.empty? && action != "slow_down"
    errors.add(:when, "takes up to #{MAX_CONDITIONS} conditions") if conditions.size > MAX_CONDITIONS

    conditions.filter_map(&:error).each { |message| errors.add(:when, message) }
  end

  def limit_makes_sense
    requests, window = limit.to_h.values_at("requests", "window_seconds")

    errors.add(:limit, "must be from 1 to 100,000 requests") unless requests.is_a?(Integer) && requests.between?(1, 100_000)
    errors.add(:limit, "needs a window from the list") unless WINDOWS.key?(window)
  end
end
