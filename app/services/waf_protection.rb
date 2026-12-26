# frozen_string_literal: true

# WafProtection — the rules that everybody needs, already written.
#
# Turning one on saves a WafRule with only its key; the conditions stay here, so
# a better list reaches everybody with the next version of the console. The ones
# with a limit can be edited, so those are copied into the rule instead.
#
# ## setup
#
# Some cannot start from a switch: the sign-in guard needs your sign-in paths,
# and "Only through Cloudflare" the hosts that are behind it. Those open a form
# the first time.
#
# Every one starts by only recording. A path that is an attack on one site is
# the front door of another: /wp-login.php is a real page where there is a
# WordPress.
class WafProtection
  Definition = Data.define(:key, :name, :description, :action, :conditions, :limit, :setup) do
    def initialize(limit: nil, setup: nil, **fields) = super

    # Whether the conditions belong to the rule and not to this list.
    def editable? = limit.present?
  end

  SIGN_IN_PATHS = %w[/login /sign-in /sign_in /users/sign_in /session].freeze
  SIGN_IN = %r{(log-?in|sign[-_]?in|sessions?)\z}i

  SCANNER_PATHS = %w[
    /.env /.git/ /.aws/ /.ssh/ /.svn/ /.htpasswd /.vscode/ /wp-login.php /wp-admin/ /wp-config /xmlrpc.php
    /phpmyadmin /phpinfo /vendor/phpunit /cgi-bin/ /actuator/ /server-status /id_rsa /etc/passwd
  ].freeze

  # Tools that announce themselves and have no business on a site you did not ask
  # them to scan. curl and python are not here: they are also your own scripts.
  ATTACK_TOOLS = %w[
    sqlmap nikto nmap masscan zgrab nuclei wpscan dirbuster gobuster feroxbuster ffuf acunetix nessus havij
  ].freeze

  ALL = [
    Definition.new(
      key: "scanner_paths", name: "Scanner paths", action: "block",
      description: "Requests for /.env, /.git, /wp-login.php and other files that only scanners look for. " \
                   "Check the matches first if one of your sites runs WordPress.",
      conditions: [{"field" => "path", "op" => "contains", "values" => SCANNER_PATHS}]
    ),
    Definition.new(
      key: "attack_tools", name: "Attack tools", action: "block",
      description: "sqlmap, Nikto, Nuclei and other tools that say who they are.",
      conditions: [{"field" => "browser", "op" => "contains", "values" => ATTACK_TOOLS}]
    ),
    Definition.new(
      key: "too_many_requests", name: "Too many requests", action: "slow_down",
      description: "More than 300 requests per minute from one IP get a 429. To leave out a payment provider or a " \
                   "monitor, allow it with a rule of yours.",
      conditions: [], limit: {"requests" => 300, "window_seconds" => 60}
    ),
    Definition.new(
      key: "sign_in_guard", name: "Sign-in guard", action: "slow_down", setup: :rule,
      description: "More than 10 sign-in attempts per minute from one IP get a 429. You say which paths sign in.",
      conditions: [], limit: {"requests" => 10, "window_seconds" => 60}
    ),
    Definition.new(
      key: "only_cloudflare", name: "Only through Cloudflare", action: "block", setup: :hosts,
      description: "Refuses who found the address of your server and goes around Cloudflare. Only for hosts that are behind it.",
      conditions: [{"field" => "proxy", "op" => "is_not", "values" => ["cloudflare"]}]
    )
  ].index_by(&:key).freeze

  def self.find(key) = ALL[key.to_s]

  # The rule of an org for a protection, saved or still to be.
  def self.rule_for(org, key) = org.waf_rules.find { |rule| rule.protection == key }

  # Turns one on, always on trial the first time. "Only through Cloudflare" goes
  # back to trial every time: a host may have left Cloudflare while it was off.
  def self.turn_on!(org, key, now: Time.current)
    rule = rule_for(org, key)
    return start(org, key, now: now).tap(&:save!) if rule.nil?

    rule.enabled = true
    rule.payload = rule.payload.merge("trial_since" => now.utc.iso8601) if find(key).setup == :hosts
    rule.tap(&:save!)
  end

  # The rule of a protection before anybody saved it.
  def self.start(org, key, servers: [], now: Time.current)
    definition = ALL.fetch(key)

    WafRule.new(org: org, payload: {
      "name" => definition.name, "action" => definition.action, "protection" => key, "limit" => definition.limit,
      "when" => (sign_in_conditions(servers, now) if key == "sign_in_guard"), "trial_since" => now.utc.iso8601
    })
  end

  # The paths that look like a sign-in among the ones that got a POST, or the
  # usual ones: a first guess for a person to correct.
  def self.sign_in_conditions(servers, now)
    posted = TrafficRequest.for_servers(servers).between(now - WafTest::WINDOW, now + 1).where(http_method: "POST")
    paths = posted.distinct.pluck(:path).grep(SIGN_IN).sort.first(10)

    [
      {"field" => "method", "op" => "is", "values" => ["POST"]},
      {"field" => "path", "op" => "is", "values" => paths.presence || SIGN_IN_PATHS}
    ]
  end
  private_class_method :sign_in_conditions
end
