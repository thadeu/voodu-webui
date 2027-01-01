# frozen_string_literal: true

# WafCondition — one line of a rule: a field, a comparison, and values of which
# any is enough.
#
# It answers three questions: can a server accept it (`error`), how does a
# person read it (`to_s`), and would this value have matched (`match?`).
#
# ## The same answer as the server
#
# The server decides in Caddy and the test on the last 24 hours decides here, so
# the two must agree. test/fixtures/files/waf_cases.json is one list of cases
# that both projects run: this one against `match?`, voodu-caddy against a real
# Caddy. Change the file in both.
#
# ## A country by its name
#
# A server knows a country by its code and nothing else. "Country contains
# united" is compared here with the names, and the server gets the codes that
# were found (`wire`).
class WafCondition
  # hint and pattern are what the empty value shows, the second one for a regex.
  Field = Data.define(:label, :column, :ops, :first_op, :hint, :pattern)

  LIST_OPS = %w[is is_not].freeze
  TEXT_OPS = %w[is is_not starts_with ends_with contains not_contains matches not_matches].freeze

  FIELDS = {
    "host" => Field.new("Host", :host, TEXT_OPS, "is", "app.example.com, *.example.com", "^(api|app)\\."),
    "ip" => Field.new("Client IP", :ip, LIST_OPS, "is", "203.0.113.7, 198.51.100.0/24", nil),
    "country" => Field.new("Country", :country, TEXT_OPS, "is", "united, korea", "^(united|south)"),
    "path" => Field.new("Path", :path, TEXT_OPS, "starts_with", "/admin", "^/wp-(admin|login)"),
    "browser" => Field.new("Browser", :browser, TEXT_OPS, "contains", "sqlmap, python", "curl/[0-7]\\."),
    "method" => Field.new("Method", :http_method, LIST_OPS, "is", "POST", nil),
    "proxy" => Field.new("Proxy", nil, LIST_OPS, "is", "cloudflare", nil)
  }.freeze

  # `proxy` belongs to a protection: on its own it is a way to take a site down.
  FORM_FIELDS = FIELDS.keys - %w[proxy]

  OPS = {
    "is" => "is", "is_not" => "is not", "starts_with" => "starts with", "ends_with" => "ends with",
    "contains" => "contains", "not_contains" => "does not contain",
    "matches" => "matches regex", "not_matches" => "does not match regex"
  }.freeze

  OPPOSITES = {"is_not" => "is", "not_contains" => "contains", "not_matches" => "matches"}.freeze

  # What the first servers with a WAF read. They refuse all the rules when one
  # of them has anything else (WafDocument#held).
  SCHEMA_1 = {
    "ip" => LIST_OPS, "country" => LIST_OPS, "method" => LIST_OPS, "proxy" => LIST_OPS,
    "path" => %w[is is_not starts_with contains], "browser" => %w[contains not_contains]
  }.freeze

  # What a method can be picked from. The last ones are only seen in scans.
  METHODS = %w[GET POST PUT PATCH DELETE HEAD OPTIONS TRACE CONNECT PROPFIND].freeze

  MAX_VALUES = 1000
  MAX_PATTERN = 500

  # A server reads the whole User-Agent and keeps only the browser's name. These
  # are the words of the User-Agent behind a name that does not have them.
  AGENTS = {
    "Chrome" => "Mozilla/ AppleWebKit/ Safari/", "Edge" => "Mozilla/ AppleWebKit/ Chrome/ Safari/ Edg/",
    "Opera" => "Mozilla/ AppleWebKit/ Chrome/ Safari/ OPR/", "Samsung Internet" => "Mozilla/ AppleWebKit/ Chrome/ Safari/ SamsungBrowser/",
    "Safari" => "Mozilla/ AppleWebKit/", "Firefox" => "Mozilla/ Gecko/", "Webview" => "Mozilla/ AppleWebKit/",
    "Go" => "go-http-client/", "Java" => "java/", "Node.js" => "node", "Facebook" => "facebookexternalhit/",
    "Headless Chrome" => "Mozilla/ HeadlessChrome/"
  }.freeze

  attr_reader :field, :op, :values

  def self.from(hash)
    new(field: hash["field"], op: hash["op"], values: Array(hash["values"]))
  end

  # What somebody typed in the form: "Brazil, us" is two countries. A regex is
  # one value, because {1,3} has a comma.
  def self.parse(field:, op:, text:)
    return new(field: field, op: op, values: [text.to_s.strip].compact_blank) if base_of(op) == "matches"

    values = text.to_s.split(/[,\n]/).map(&:strip).compact_blank.uniq
    values = values.map { |value| tidy(field, value) } if base_of(op) == "is"

    new(field: field, op: op, values: values)
  end

  # The comparison without its negation.
  def self.base_of(op) = OPPOSITES.fetch(op, op)

  # nil when a server cannot read it. \C is the one thing that only this side
  # accepts.
  def self.pattern(text)
    return if text.bytesize > MAX_PATTERN || text.match?(/\\C/)

    regex = RE2::Regexp.new("(?i)(?:#{text})", log_errors: false)

    regex if regex.ok? && RE2::Regexp.new(text, log_errors: false).ok?
  end

  def self.tidy(field, value)
    case field
    when "country" then Country::NAMES.key(value) || Country::NAMES.find { |_, name| name.casecmp?(value) }&.first || value.upcase
    when "method" then value.upcase
    when "host" then value.downcase
    else value
    end
  end

  # Caddy decodes the path, joins repeated slashes and resolves the dots before
  # it compares: "//%2e/.env" is "/.env".
  def self.clean_path(raw)
    path = CGI.unescapeURIComponent(raw.to_s).scrub
    clean = path.split("/").each_with_object([]) do |segment, kept|
      next if segment.empty? || segment == "."

      (segment == "..") ? kept.pop : kept << segment
    end

    clean.empty? ? "/" : "/#{clean.join("/")}#{"/" if path.end_with?("/")}"
  end

  def self.address?(value)
    value.match?(%r{\A[\h.:]+(/\d{1,3})?\z}) && IPAddr.new(value).present?
  rescue IPAddr::Error
    false
  end

  def initialize(field:, op:, values:)
    @field = field.to_s
    @op = op.to_s
    @values = values.map(&:to_s)
  end

  def to_h = {"field" => field, "op" => op, "values" => values}

  # What a server gets.
  def wire
    return to_h unless field == "country" && base != "is"

    {"field" => field, "op" => (negated? ? "is_not" : "is"), "values" => codes}
  end

  # The version of the rules that a server must read to run it.
  def schema = SCHEMA_1.fetch(field, []).include?(wire["op"]) ? 1 : 2

  # A closed list is picked from, and any other value is typed.
  def listed? = base == "is"

  # Whether the requests of the past can answer it. Who asked through which
  # proxy is not recorded, and of the User-Agent only the name of the browser.
  def testable? = field != "proxy" && (field != "browser" || base == "contains")

  # Why a server would refuse it, or nil.
  def error
    return "has a field that does not exist" unless FIELDS.key?(field)

    label = FIELDS.fetch(field).label
    return "#{label} cannot be compared with \"#{OPS.fetch(op, op)}\"" unless FIELDS.fetch(field).ops.include?(op)
    return "#{label} needs a value" if values.empty?
    return "#{label} takes up to #{MAX_VALUES} values" if values.size > MAX_VALUES

    wrong = values.find { |value| !accepts?(value) }

    "#{label}: #{wrong.truncate(60).inspect} #{complaint}" if wrong
  end

  # `value` is what the request had, as a server records it. nil means that the
  # server could not tell.
  def match?(value)
    value = "" if value.nil? && field == "browser"
    return false if value.nil?

    includes?(value) != negated?
  end

  # hide — who may not see addresses reads the rule without them.
  def to_s(hide_ips: false)
    shown = values.map { |value| (field == "country" && listed?) ? Country.name_of(value) : value }
    shown = [shown.one? ? "an address" : "#{shown.size} addresses"] if field == "ip" && hide_ips
    shown = [*shown.first(2), "#{shown.size - 2} more"] if shown.size > 3

    "#{FIELDS.fetch(field).label} #{OPS.fetch(op)} #{shown.to_sentence(two_words_connector: " or ", last_word_connector: " or ")}"
  end

  private

  def base = self.class.base_of(op)

  def negated? = op != base

  def includes?(value)
    case field
    when "ip" then ranges.any? { |range| range.include?(IPAddr.new(value)) }
    when "host" then host?(value.sub(/:\d+\z/, ""))
    when "path" then text?(self.class.clean_path(value))
    when "browser" then text?("#{value} #{AGENTS[value]}")
    when "country" then codes.include?(value)
    else values.include?(value)
    end
  end

  def codes = @codes ||= listed? ? values : Country::NAMES.select { |_, name| text?(name) }.keys

  def ranges = @ranges ||= values.map { |value| IPAddr.new(value) }

  def lowered = @lowered ||= values.map(&:downcase)

  def patterns = @patterns ||= values.filter_map { |value| self.class.pattern(value) }

  def host?(host)
    return text?(host) unless base == "is"

    values.any? { |value| WafHost.match?(value, host) }
  end

  # Case never matters.
  def text?(text, wanted = lowered)
    return patterns.any? { |pattern| pattern.match?(text) } if base == "matches"

    text = text.downcase

    wanted.any? do |value|
      case base
      when "starts_with" then text.start_with?(value)
      when "ends_with" then text.end_with?(value)
      when "contains" then text.include?(value)
      else text == value
      end
    end
  end

  # The same checks as voodu-caddy. A path takes no glob or escape: Caddy would
  # read it as a pattern and match something else.
  def accepts?(value)
    return false if base == "matches" && (value.blank? || self.class.pattern(value).nil?)

    case field
    when "ip" then self.class.address?(value)
    when "country" then listed? ? Country.known?(value) : country_named?(value)
    when "host" then base == "matches" || (listed? ? WafHost.valid?(value) : WafHost.text?(value))
    when "method" then value.match?(/\A[A-Z]{1,20}\z/)
    when "proxy" then value == "cloudflare"
    when "path" then base == "matches" || path_text?(value)
    else value.strip.present? && value.length <= 200
    end
  end

  # A word that is in no name would save a rule that never does anything.
  def country_named?(value) = Country::NAMES.each_value.any? { |name| text?(name, [value.downcase]) }

  def path_text?(value)
    return false if value.match?(/[*?\[\]\\%{}[:space:]]/)

    whole_start = base.in?(%w[is starts_with])

    !whole_start || value.start_with?("/")
  end

  def complaint
    return "is not a regex that the server can read (RE2 syntax, up to #{MAX_PATTERN} characters)" if base == "matches" && values.any? { |value| self.class.pattern(value).nil? }

    case field
    when "ip" then "is not an IP address or a range"
    when "country" then listed? ? "is not a country" : "finds no country"
    when "path" then path_complaint
    when "host" then listed? ? "is not a host, or a wildcard like *.example.com" : "cannot be in a host"
    else "is not valid"
    end
  end

  def path_complaint
    "#{"must start with / and " if base.in?(%w[is starts_with])}cannot have spaces or * ? [ ] \\ % { }"
  end
end
