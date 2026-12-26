# frozen_string_literal: true

# WafCloudflareProof — whether "Only through Cloudflare" may start blocking.
#
# On a host that is not behind Cloudflare this rule refuses everybody, so it
# needs proof first: a request of that host that did come through, on every
# server that serves it.
#
# On trial the rule marks each request that went around Cloudflare. A request
# without the mark came through, but only if the rule was there to see it, which
# is why this is strict about what counts:
#
#   - nothing before the server ran these rules (WafSync#running_since);
#   - nothing that another rule decided first, or that skips the rules.
class WafCloudflareProof
  WINDOW = 24.hours

  # Certificate checks and this console never go through the rules.
  SKIPPED = "/.well-known/acme-challenge/%"

  # The clocks of the two machines, and a request that was already on its way.
  MARGIN = 1.minute

  def initialize(rule, now: Time.current)
    @rule = rule
    @servers = rule.org.servers.to_a
    @now = now
  end

  # Why it cannot start yet, in a sentence, or nil.
  def missing
    return "The WAF is off. Turn it on, so it can see who comes through Cloudflare." if WafDocument.mode_of(@rule.org) == "off"

    @rule.hosts.filter_map { |host| missing_for(host) }.first
  end

  private

  def missing_for(host)
    serving = @servers.select { |server| requests(server, host, @now - WINDOW).exists? }
    return "#{host} had no request in the last 24 hours, so there is no proof that it is behind Cloudflare." if serving.empty?

    waiting = serving.find { |server| since(server).nil? }
    return "#{waiting.name} is not running this rule yet, so there is no proof that #{host} is behind Cloudflare." if waiting

    around = serving.find { |server| !came_through?(server, host) }
    return if around.nil?

    "No request of #{host} came through Cloudflare on #{around.name} yet. If it is not behind Cloudflare, this rule would take it offline."
  end

  def came_through?(server, host)
    requests(server, host, since(server)).where(waf: nil)
      .where("waf_seen IS NULL OR waf_seen NOT LIKE ?", "%,#{@rule.id}%")
      .where.not("path LIKE ?", SKIPPED).exists?
  end

  def requests(server, host, from) = TrafficRequest.for_servers([server]).between(from, @now + 1).where(host: host)

  def since(server)
    sync = WafSync.new(TrafficSetting.of(server), now: @now)
    return if sync.running_since.nil? || sync.inactive.key?(@rule.id)

    [sync.running_since + MARGIN, @now - WINDOW].max
  end
end
