# frozen_string_literal: true

# WafDocument — everything one server needs to know about the WAF, in the shape
# its controller reads (PUT /traffic/waf).
#
# Your own rules come before the ready-made ones, so an "allow" of yours is
# always heard first.
#
# ## Servers with an older Caddy plugin
#
# One rule that the plugin cannot read makes it refuse them all, and then no
# change would reach that server. So a rule that is too new for it stays here
# (`held`), and goes by itself after the plugin is updated.
class WafDocument
  MODES = %w[off record block].freeze

  UPDATE = "vd plugins:install thadeu/voodu-caddy"

  def self.mode_of(org) = org.waf["mode"].presence_in(MODES) || "off"

  def initialize(server, setting: TrafficSetting.of(server), now: Time.current)
    @server = server
    @setting = setting
    @org = server.org
    @now = now
  end

  # Nothing was ever set here. Such a console sends nothing: the server may be
  # taking its rules from another one.
  def blank? = @org.waf["mode"].blank? && @org.waf_rules.empty?

  def to_h
    {"mode" => self.class.mode_of(@org), "protected_hosts" => protected_hosts, "rules" => rules.map { |rule| wire(rule) }}
  end

  # {"rule id" => why this server does not get it}
  def held
    too_new = due.reject { |rule| readable?(rule) }

    too_new.to_h { |rule| [rule.id, "the Caddy plugin of #{@server.name} is too old for it, so it does not run there. Update it with #{UPDATE}"] }
  end

  # The same document always has the same digest, so a sync knows when there is
  # something to send without asking what changed.
  def digest = Digest::SHA256.hexdigest(to_h.to_json)

  # The address of this console never goes through the rules. It may run behind
  # the very server it is configuring, and a bad rule would lock its author out.
  def protected_hosts
    configured = ENV["APP_BASE_URL"].present? ? URI(ENV["APP_BASE_URL"]).host : nil

    [configured, *@org.waf["hosts"]].compact_blank.uniq.sort
  end

  private

  def rules = due.select { |rule| readable?(rule) }

  def due
    @due ||= begin
      ready, own = @org.waf_rules.partition(&:protection)

      (own + ready).select { |rule| runs?(rule) }
    end
  end

  def readable?(rule) = rule.schema <= @setting.waf_schema

  # A limit has no way to only count on the server, so on trial it stays here
  # and WafTest works out who would have passed it.
  def runs?(rule)
    rule.enabled? && rule.for_server?(@server) && !rule.expired?(now: @now) && !(rule.trial? && rule.action == "slow_down")
  end

  def wire(rule)
    {
      "id" => rule.id, "name" => rule.name, "when" => rule.conditions.map(&:wire), "hosts" => rule.hosts,
      "action" => rule.effective_action, "expires_at" => rule.expires_at&.utc&.iso8601,
      "limit" => (rule.limit if rule.effective_action == "slow_down")
    }.compact
  end
end
