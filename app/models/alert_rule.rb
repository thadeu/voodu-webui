# frozen_string_literal: true

# AlertRule — one operator-defined threshold over the metrics
# warehouse. Four metric kinds map onto the warehouse series the
# /metrics page already charts:
#
#   cpu    → cpu_percent        (host via source=system, or pod)
#   memory → used ÷ total %     (host) / usage ÷ cgroup limit % (pod)
#   disk   → used ÷ total %     (host only — pods have no disk series)
#   req_s  → req_count ÷ bucket (ingress; per-deployment only, since
#                                ingress samples carry scope+name)
#
# Three more watch the server's FreeSWITCH, through the overview samples the
# voodu-fswapi plugin's sync writes (source=fswapi). They target the server
# itself (target_kind "host"), and only a server with that plugin:
#
#   fs_calls    → fs_calls      active calls ≥ N
#   fs_idle_cpu → fs_idle_cpu   FreeSWITCH's idle CPU ≤ X %
#   fs_down     → 1 − fs_up     FreeSWITCH did not answer (ESL down, password
#                               refused, API pod down). Fixed condition:
#                               "down for N minutes" — no threshold to tune.
#
# Three more read the requests of the ingress (TrafficAlert): traffic_5xx_rate,
# traffic_spike and waf_blocked. They target the whole server, which means each
# of its sites, or one site (target_kind "site", its host in target_name). Their
# number is already about the whole window, so it fires as soon as it breaches.
#
# Targets reuse the /metrics PodPicker addressing: host, or a
# (scope, resource_name) pair — NEVER a replica id, so rules survive
# pod churn (replica ids rotate on every restart, resource names
# don't).
#
# `firing`/`last_*` are evaluator-cached state for cheap rendering;
# the open AlertEvent row is the source of truth for the episode.
class AlertRule < ApplicationRecord
  # org — the owner (M3). server — the TARGET server this rule monitors (∈ org).
  # A rule is org-level (listed on the org's /alerts) but watches exactly one
  # server, so `server` stays the addressing target the evaluator runs against.
  belongs_to :org
  belongs_to :server
  has_many :alert_events, dependent: :destroy
  has_many :alert_rule_destinations, dependent: :destroy
  has_many :alert_destinations, through: :alert_rule_destinations

  # METRIC_GROUPS — every metric a rule can watch, grouped the way the form
  # shows them. "General" is the core warehouse; every other group belongs to
  # one plugin (`plugin`: its name) and only applies to a server where that
  # plugin is installed. A plugin that brings alertable metrics adds ONE
  # entry here — the form grows a group, the plugin gate and the form's
  # target constraint follow — plus its series in AlertEvaluator#fetch_series
  # and its units below.
  #
  # `label` is the option as listed under its group; `title` is what the
  # closed select shows, where the group heading is not there to say whose
  # metric it is.
  METRIC_GROUPS = [
    {
      label: "General", plugin: nil,
      metrics: [
        {kind: "cpu", label: "CPU usage (%)"},
        {kind: "memory", label: "Memory usage (%)"},
        {kind: "disk", label: "Disk usage (%)"},
        {kind: "req_s", label: "Requests per second"}
      ]
    },
    {
      label: "Traffic", plugin: nil,
      metrics: [
        {kind: "traffic_5xx_rate", label: "5xx responses (%)"},
        {kind: "traffic_spike", label: "Times above normal"},
        {kind: "waf_blocked", label: "Blocked by the WAF"}
      ]
    },
    {
      label: "FreeSWITCH", plugin: "fswapi",
      metrics: [
        {kind: "fs_calls", label: "Active calls"},
        {kind: "fs_idle_cpu", label: "Idle CPU (%)"},
        {kind: "fs_down", label: "Unavailable"}
      ]
    }
  ].freeze

  METRIC_KINDS = METRIC_GROUPS.flat_map { |g| g[:metrics].map { |m| m[:kind] } }.freeze

  # PLUGIN_FOR — metric kind → the plugin it needs (only plugin groups).
  PLUGIN_FOR = METRIC_GROUPS.select { |g| g[:plugin] }
    .flat_map { |g| g[:metrics].map { |m| [m[:kind], g[:plugin]] } }.to_h.freeze

  # FS_KINDS — read the voodu-fswapi overview (the evaluator and the label key
  # on it; the plugin gate reads PLUGIN_FOR).
  FS_KINDS = METRIC_GROUPS.find { |g| g[:plugin] == "fswapi" }[:metrics].map { |m| m[:kind] }.freeze

  TRAFFIC_KINDS = METRIC_GROUPS.find { |g| g[:label] == "Traffic" }[:metrics].map { |m| m[:kind] }.freeze

  # FIXED_CONDITION_KINDS — a state, not a number: the condition is pinned
  # (see pin_fs_down_condition) and the form hides direction + threshold.
  FIXED_CONDITION_KINDS = %w[fs_down].freeze

  # Unit per kind, the one place every surface (form, tables, cards, webhook
  # {{unit}}) reads it from.
  UNITS = {
    "cpu" => "%", "memory" => "%", "disk" => "%", "req_s" => "req/s",
    "fs_calls" => "calls", "fs_idle_cpu" => "%", "fs_down" => "",
    "traffic_5xx_rate" => "%", "traffic_spike" => "× normal", "waf_blocked" => "requests"
  }.freeze
  TARGET_KINDS = %w[host pod site].freeze
  COMPARATORS = %w[gte lte].freeze

  # Sustained-for window, in whole minutes. Floor of 1 minute = 4 warehouse
  # buckets — enough samples that one noisy 15s tick can't fire alone. Cap of
  # 24h so a typo (90000) can't turn one evaluation into a day-long warehouse
  # scan. The form speaks minutes (`duration_minutes`); the column, the
  # evaluator and the API speak seconds.
  MIN_DURATION_MINUTES = 1
  MAX_DURATION_MINUTES = 1440

  # Percent-typed kinds share the 0–100 threshold bound; req_s is an
  # open-ended rate.
  PERCENT_KINDS = %w[cpu memory disk fs_idle_cpu traffic_5xx_rate].freeze

  validates :name, presence: true, length: {maximum: 64},
    uniqueness: {scope: :server_id}
  validates :metric_kind, inclusion: {in: METRIC_KINDS}
  validates :target_kind, inclusion: {in: TARGET_KINDS}
  validates :comparator, inclusion: {in: COMPARATORS}
  validates :duration_seconds, numericality: {
    only_integer: true,
    greater_than_or_equal_to: MIN_DURATION_MINUTES * 60,
    less_than_or_equal_to: MAX_DURATION_MINUTES * 60
  }
  # The form assigns minutes; validate what the operator typed, in the unit
  # they typed it, so "2.5" or "0" is refused with a message about minutes
  # rather than a seconds message they never saw.
  validates :duration_minutes, numericality: {
    only_integer: true,
    greater_than_or_equal_to: MIN_DURATION_MINUTES,
    less_than_or_equal_to: MAX_DURATION_MINUTES
  }, if: -> { defined?(@duration_minutes) }
  validates :threshold, numericality: {greater_than: 0}
  validates :threshold, numericality: {less_than_or_equal_to: 100},
    if: -> { PERCENT_KINDS.include?(metric_kind) }

  validates :target_scope, :target_name, presence: true,
    if: -> { target_kind == "pod" }
  validates :target_name, presence: true, if: -> { target_kind == "site" }

  # org is canonically the TARGET server's org — a rule can't watch a server in
  # a different org (target_server_in_org enforces it). Derive it so building a
  # rule off `server.alert_rules` (or any server) never needs org spelled out;
  # `||=` leaves an explicitly-set (possibly forged) org for the guard to reject.
  before_validation :derive_org_from_server

  # fs_down has one meaning — "down" — so its condition is not the operator's
  # to set: ≥ 1 on the 0/1 down series. Pinned here, whatever the form sent.
  before_validation :pin_fs_down_condition

  validate :disk_is_host_only
  validate :req_s_is_deployment_only
  validate :traffic_watches_sites
  validate :plugin_kinds_need_their_plugin
  validate :target_server_in_org
  validate :destinations_in_org

  scope :enabled, -> { where(enabled: true) }

  def self.firing_count_for(server_id)
    where(server_id: server_id, firing: true, enabled: true).count
  end

  # Starter rules — host-level safety net. No req/s default: request
  # rates are app-specific, there is no universal threshold worth
  # pre-installing. find_or_create_by! keys on (server, name) so the
  # button is idempotent — re-clicking never duplicates or resets
  # thresholds the operator has since tuned.
  DEFAULTS = [
    {name: "Host disk ≥ 85%", metric_kind: "disk", threshold: 85.0},
    {name: "Host CPU ≥ 90%", metric_kind: "cpu", threshold: 90.0},
    {name: "Host memory ≥ 90%", metric_kind: "memory", threshold: 90.0}
  ].freeze

  def self.create_defaults!(server)
    DEFAULTS.map do |attrs|
      server.alert_rules.find_or_create_by!(name: attrs[:name]) do |rule|
        # org — the rule is owned by the target server's org (M3).
        rule.org = server.org
        rule.metric_kind = attrs[:metric_kind]
        rule.target_kind = "host"
        rule.comparator = "gte"
        rule.threshold = attrs[:threshold]
        rule.duration_seconds = 300
      end
    end
  end

  def open_event
    alert_events.firing.first
  end

  # Destinations to notify for a fire/resolve `transition`. An empty
  # explicit selection means "all" — the same convention the logs
  # PodScopePicker uses (no rows checked = all pods). So a rule with
  # no join rows fans out to every enabled server destination that
  # wants this transition; a rule with rows uses exactly that subset
  # (still filtered by enabled + the destination's firing/resolved
  # toggle).
  # destinations_for — the enabled destinations to notify for `transition`. An
  # empty selection means DON'T SEND (the honest default) — a rule notifies only
  # the destinations explicitly wired to it, never a surprise fan-out. Checking
  # "Select all" is how the operator opts into every destination.
  def destinations_for(transition)
    alert_destinations.select { |d| d.enabled? && d.notifies?(transition) }
  end

  # Params to deep-link this rule's target into /metrics so the
  # operator lands straight on the relevant chart grid. Host rules go
  # to the host scope; pod rules resolve a current replica's container
  # name (the metrics page keys pod scope by container, not by
  # deployment). A deployment with no live replica falls back to the
  # host grid rather than a blank pod view.
  def metrics_link_params
    return {scope_kind: "host"} if host_target?

    container = server.pods
      .where(scope: target_scope, resource_name: target_name)
      .order(:container_name).limit(1).pick(:container_name)

    container ? {scope_kind: "pod", scope_id: container} : {scope_kind: "host"}
  end

  def host_target?
    target_kind == "host"
  end

  # target_label — human "what this watches". Both shapes name the SERVER (M3:
  # rules are org-level, so "web/web" alone is ambiguous across servers). Host →
  # "host <server>"; pod → "<server> · <scope>/<name>". Snapshotted onto events
  # at fire time, so history says which server fired.
  def target_label
    return "FreeSWITCH #{server.name}" if fs_kind?
    return "#{server.name} · #{site || "every site"}" if traffic_kind?

    host_target? ? "host #{server.name}" : "#{server.name} · #{target_scope}/#{target_name}"
  end

  def traffic_kind? = TRAFFIC_KINDS.include?(metric_kind)

  # The host of the one site it watches, or nil for all of them.
  def site = (target_name if target_kind == "site")

  def fs_kind?
    FS_KINDS.include?(metric_kind)
  end

  def unit
    self.class.unit_for(metric_kind)
  end

  def self.unit_for(metric_kind)
    UNITS.fetch(metric_kind.to_s, "")
  end

  def comparator_symbol
    (comparator == "gte") ? "≥" : "≤"
  end

  # duration_minutes — the form-facing unit. Reads back what was assigned (so
  # a rejected "2.5" re-renders as typed), else the column converted.
  def duration_minutes
    return @duration_minutes if defined?(@duration_minutes)
    return nil if duration_seconds.nil?

    duration_seconds / 60
  end

  def duration_minutes=(value)
    @duration_minutes = value.is_a?(String) ? value.strip : value
    self.duration_seconds = begin
      Integer(@duration_minutes.to_s, 10) * 60
    rescue ArgumentError
      nil
    end
  end

  # "5m" / "2h" / "90m" — whole hours collapse, anything else stays in minutes.
  def duration_label
    secs = duration_seconds.to_i
    return "#{secs}s" if secs < 60

    mins = secs / 60
    (mins >= 60 && mins % 60 == 0) ? "#{mins / 60}h" : "#{mins}m"
  end

  # "92.3" — the bare rounded number (1 decimal, trailing .0 trimmed),
  # no unit. Shared by format_metric_value and the webhook template
  # tokens so a value never renders with 14 decimals of float noise.
  def self.format_metric_number(value)
    return "" if value.nil?

    rounded = value.to_f.round(1)
    (rounded % 1 == 0) ? rounded.to_i.to_s : rounded.to_s
  end

  # "92.3%" / "3.2 req/s" — the one value formatter every surface
  # (firing cards, rules table, history rows) shares, so a value
  # never renders with the unit glued differently in two places.
  def self.format_metric_value(value, metric_kind)
    return "—" if value.nil?
    return (value.to_f >= 1) ? "down" : "up" if metric_kind == "fs_down"

    unit = unit_for(metric_kind)
    suffix = (unit == "%") ? "%" : " #{unit}"

    "#{format_metric_number(value)}#{suffix}"
  end

  def format_value(value)
    self.class.format_metric_value(value, metric_kind)
  end

  # "≥ 85% for 5m" — the one condition string every surface renders.
  def condition_label
    return "down for #{duration_label}" if metric_kind == "fs_down"

    "#{comparator_symbol} #{format_value(threshold)} #{traffic_kind? ? "in" : "for"} #{duration_label}"
  end

  # disable! — pause the rule AND close any open episode. A paused
  # rule must not keep the badge red: the operator explicitly said
  # "stop watching this", so the honest state is resolved-by-pause.
  def disable!
    transaction do
      open_event&.update!(state: "resolved", resolved_at: Time.current)
      update!(enabled: false, firing: false, firing_since: nil, last_status: nil)
    end
  end

  # Columns whose change invalidates an open episode: the episode
  # snapshotted the OLD condition (threshold/metric/target), and the
  # evaluator would otherwise resolve it later using the NEW metric's
  # series — closing a req/s episode with a CPU number, etc.
  EPISODE_INVALIDATING = %w[metric_kind target_kind target_scope target_name comparator threshold].freeze

  # clear_episode_on_change! — when a FIRING rule's condition is
  # edited, close the stale open episode and drop the firing flag.
  # The next evaluation tick re-opens a fresh episode against the new
  # condition if it still breaches. No-op when nothing condition-y
  # changed (e.g. a rename), so editing a firing rule's name doesn't
  # disrupt the live incident.
  def clear_episode_on_change!
    return unless firing?
    return if (saved_changes.keys & EPISODE_INVALIDATING).empty?

    transaction do
      open_event&.update!(state: "resolved", resolved_at: Time.current)
      update_columns(firing: false, firing_since: nil, last_status: nil, last_value: nil)
    end
  end

  private

  def derive_org_from_server
    self.org ||= server&.org
  end

  # target_server_in_org — the monitored server MUST belong to this rule's org
  # (M3 anti cross-org injection): a rule can never watch a server outside the
  # org it's listed under, so a forged server_id for another org's server is
  # rejected at save (mirrors the dashboard panel server_id guard).
  def target_server_in_org
    return if server_id.blank? || org_id.blank?
    return if server&.org_id == org_id

    errors.add(:server, "must be a server in this org")
  end

  # destinations_in_org — every notified destination MUST belong to this rule's
  # org. Defense in depth behind AlertRulesController#org_destination_ids: this
  # catches the create path and any other caller, but it CANNOT be the only
  # guard, because assigning `alert_destination_ids` on a persisted rule writes
  # the join rows before validation runs. `alert_rule_destinations` has no
  # org_id, so a cross-org row is invisible to every query downstream — the
  # delivery job re-checks for exactly that reason.
  def destinations_in_org
    return if org_id.blank?
    return if alert_destinations.all? { |destination| destination.org_id == org_id }

    errors.add(:alert_destinations, "must belong to this org")
  end

  def pin_fs_down_condition
    return unless metric_kind == "fs_down"

    self.comparator = "gte"
    self.threshold = 1
  end

  # A plugin metric watches what that plugin runs on the server (target
  # "host" = the server), and needs the plugin whose samples it reads —
  # without it the rule would sit on "no data" forever.
  def plugin_kinds_need_their_plugin
    plugin = PLUGIN_FOR[metric_kind]

    return unless plugin

    if target_kind != "host"
      errors.add(:target_kind, "plugin metrics watch the server — pick its Host row")
    elsif server && !server.plugin_installed?(plugin)
      errors.add(:target_kind, "this server has no #{plugin} plugin")
    end
  end

  def traffic_watches_sites
    return if target_kind != (traffic_kind? ? "pod" : "site")

    errors.add(:target_kind, traffic_kind? ? "watches the sites of a server: pick its Host row or one site" : "a site only has traffic metrics")
  end

  def disk_is_host_only
    return unless metric_kind == "disk" && target_kind == "pod"

    errors.add(:target_kind, "disk usage is only sampled at the host level")
  end

  def req_s_is_deployment_only
    return unless metric_kind == "req_s" && target_kind == "host"

    errors.add(:target_kind, "req/s is sampled per deployment — pick one")
  end
end
