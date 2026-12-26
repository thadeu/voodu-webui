# frozen_string_literal: true

# WafProtection — the rules that everybody needs, already written.
#
# Turning one on saves a WafRule with only its key; the conditions stay here, so
# a better list reaches everybody with the next version of the console.
#
# Every one starts by only recording. A path that is an attack on one site is
# the front door of another: /wp-login.php is a real page where there is a
# WordPress.
class WafProtection
  Definition = Data.define(:key, :name, :description, :action, :conditions)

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
    )
  ].index_by(&:key).freeze

  def self.find(key) = ALL[key.to_s]

  # The rule of an org for a protection, saved or still to be.
  def self.rule_for(org, key) = org.waf_rules.find { |rule| rule.protection == key }

  # Turns one on, always on trial the first time.
  def self.turn_on!(org, key, now: Time.current)
    definition = ALL.fetch(key)
    rule = rule_for(org, key)
    return rule.tap { rule.update!(enabled: true) } if rule

    org.waf_rules.create!(payload: {
      "name" => definition.name, "action" => definition.action, "when" => definition.conditions,
      "protection" => key, "trial_since" => now.utc.iso8601
    })
  end
end
