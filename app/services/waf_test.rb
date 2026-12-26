# frozen_string_literal: true

# WafTest — what a rule would have done to the requests of the last 24 hours,
# before anybody turns it on.
#
#   test = WafTest.new(rule, servers, my_ip: request.remote_ip)
#   test.matched     # => 37
#   test.warnings    # => ["It matches your own address, 203.0.113.7."]
#
# Each condition is decided in Ruby over the distinct values of its field
# (WafCondition, which agrees with Caddy) and the counting is left to SQL: a day
# has many requests and few different paths.
#
# ## What it cannot know
#
# A server groups ids in paths and keeps only the browser's name, so a rule
# about /users/42 or about a version of a browser is tested approximately.
class WafTest
  WINDOW = 24.hours

  # Above this share, a rule is probably about your visitors and not about abuse.
  WIDE = 0.2

  # Search engines and most webhooks and monitors come from there.
  BUSY_COUNTRY = "US"

  def initialize(rule, servers, my_ip: nil, now: Time.current)
    @rule = rule
    @servers = servers
    @my_ip = my_ip
    @now = now
  end

  # `proxy` is a fact of the connection that no server records.
  def possible? = @rule.conditions.none? { |condition| condition.field == "proxy" }

  def total = @total ||= all.count

  # For a limit, only what passed it.
  def matched = @matched ||= limit? ? excess.values.sum : scope.count

  def share = total.zero? ? 0.0 : matched.to_f / total

  def limit? = @rule.action == "slow_down"

  # How many addresses would have been told to wait.
  def limited_visitors = excess.size

  def countries(count: 4)
    scope.group(:country).order(Arel.sql("COUNT(*) DESC")).limit(count).count
  end

  def paths(count: 3)
    scope.group(:path).order(Arel.sql("COUNT(*) DESC")).limit(count).count
  end

  # Whether a request of the person who writes the rule was caught, or the next
  # one will be.
  def mine?
    return false if @my_ip.blank?
    return @mine if defined?(@mine)

    @mine = by_address? || (limit? ? excess.key?(network(@my_ip)) : scope.exists?(ip: @my_ip))
  end

  def warnings = [mine_warning, wide_warning, forever_warning, country_warning].compact

  private

  def hurts? = @rule.action.in?(WafRule::TRIABLE)

  def mine_warning = ("It matches your own address, #{@my_ip}." if hurts? && mine?)

  def wide_warning
    "It matches #{(share * 100).round}% of all requests. Check that they are not your visitors." if hurts? && share > WIDE
  end

  def forever_warning
    return unless hurts? && @rule.expires_at.nil? && @rule.conditions.any? { |condition| condition.field == "ip" && condition.op == "is" }

    "It blocks an address and never ends. Addresses change owner: 7 days is usually enough."
  end

  def country_warning
    return unless hurts? && @rule.conditions.any? { |condition| condition.field == "country" && condition.match?(BUSY_COUNTRY) }

    "It includes the United States, where Googlebot, webhooks and uptime monitors usually come from."
  end

  # Only addresses in the rule, and mine is one of them.
  def by_address?
    conditions = @rule.conditions

    conditions.any? && conditions.all? { |condition| condition.field == "ip" && condition.match?(@my_ip) }
  end

  def all = @all ||= TrafficRequest.for_servers(@servers).between(@now - WINDOW, @now + 1)

  def scope = @scope ||= @rule.conditions.reduce(places) { |rows, condition| narrow(rows, condition) }

  def places
    rows = TrafficRequest.for_servers(@servers.select { |server| @rule.for_server?(server) }).between(@now - WINDOW, @now + 1)

    @rule.hosts.any? ? rows.where(host: @rule.hosts) : rows
  end

  def narrow(rows, condition)
    column = WafCondition::FIELDS.fetch(condition.field).column
    return rows.none if column.nil?

    rows.where(column => rows.distinct.pluck(column).select { |value| condition.match?(value) })
  end

  # {visitor => requests above the limit}. The server counts a sliding window
  # and an IPv6 /64 as one visitor; here the windows are fixed, which is close
  # enough to choose a number.
  def excess
    @excess ||= begin
      window = @rule.limit["window_seconds"]
      visitors = scope.group(Arel.sql("COALESCE(ip, visitor)"), Arel.sql("ts_epoch / #{window.to_i}")).count
      per_window = visitors.each_with_object(Hash.new(0)) { |((who, slot), count), sums| sums[[network(who), slot]] += count }

      per_window.each_with_object(Hash.new(0)) do |((who, _), count), over|
        over[who] += count - @rule.limit["requests"] if count > @rule.limit["requests"]
      end
    end
  end

  def network(who)
    return who unless who.to_s.include?(":")

    IPAddr.new(who).mask(64).to_s
  rescue IPAddr::Error
    who
  end
end
