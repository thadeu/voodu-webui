# frozen_string_literal: true

# TrafficAlertSwitches — the three alerts of Traffic Configurations, on or off.
#
# A switch is a normal alert rule about the whole server, and fine tuning stays
# in Alerts. Turning it off pauses the rule and does not delete it, so a
# threshold somebody chose there is still there when it comes back.
class TrafficAlertSwitches
  Alert = Data.define(:kind, :name, :threshold, :minutes)

  ALL = {
    "alert_5xx" => Alert.new("traffic_5xx_rate", "5xx above 5%", 5, 5),
    "alert_spike" => Alert.new("traffic_spike", "Traffic 5 times above normal", 5, 10),
    "alert_waf" => Alert.new("waf_blocked", "WAF blocked more than 500", 500, 10)
  }.freeze

  def self.on?(server, name) = rules_of(server, name).any?(&:enabled?)

  def self.set(server, name, on)
    rules = rules_of(server, name)
    return rules.select(&:enabled?).each(&:disable!) unless on
    return if rules.any?(&:enabled?)
    return create(server, ALL.fetch(name)) if rules.empty?

    rules.each { |rule| rule.update!(enabled: true, last_status: nil) }
  end

  def self.rules_of(server, name)
    server.alert_rules.where(metric_kind: ALL.fetch(name).kind, target_kind: "host").to_a
  end
  private_class_method :rules_of

  # A new one tells every destination there is: a rule that notifies nobody is
  # not what somebody means by turning an alert on.
  def self.create(server, alert)
    taken = server.alert_rules.exists?(name: alert.name)

    server.alert_rules.create!(
      org: server.org, name: taken ? "#{alert.name} (Traffic)" : alert.name, metric_kind: alert.kind, target_kind: "host",
      comparator: "gte", threshold: alert.threshold, duration_minutes: alert.minutes,
      alert_destinations: server.org.alert_destinations.enabled.to_a
    )
  end
  private_class_method :create
end
