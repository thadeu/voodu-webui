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
class WafCondition
  Field = Data.define(:label, :column, :ops, :hint)

  FIELDS = {
    "ip" => Field.new("Client IP", :ip, %w[is is_not], "203.0.113.7, 198.51.100.0/24"),
    "country" => Field.new("Country", :country, %w[is is_not], "Brazil, US"),
    "path" => Field.new("Path", :path, %w[is is_not starts_with contains], "/admin"),
    "browser" => Field.new("Browser", :browser, %w[contains not_contains], "sqlmap, python"),
    "method" => Field.new("Method", :http_method, %w[is is_not], "POST"),
    "proxy" => Field.new("Proxy", nil, %w[is is_not], "cloudflare")
  }.freeze

  # `proxy` belongs to a protection: on its own it is a way to take a site down.
  FORM_FIELDS = FIELDS.keys - %w[proxy]

  OPS = {
    "is" => "is", "is_not" => "is not", "starts_with" => "starts with", "contains" => "contains",
    "not_contains" => "does not contain"
  }.freeze

  # What a method can be picked from. The last ones are only seen in scans.
  METHODS = %w[GET POST PUT PATCH DELETE HEAD OPTIONS TRACE CONNECT PROPFIND].freeze

  MAX_VALUES = 1000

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

  # What somebody typed in the form: "Brazil, us" is two countries.
  def self.parse(field:, op:, text:)
    values = text.to_s.split(/[,\n]/).map(&:strip).compact_blank.uniq

    new(field: field, op: op, values: values.map { |value| tidy(field, value) })
  end

  def self.tidy(field, value)
    case field
    when "country" then Country::NAMES.key(value) || Country::NAMES.find { |_, name| name.casecmp?(value) }&.first || value.upcase
    when "method" then value.upcase
    else value
    end
  end

  # Caddy decodes the path, ignores case, joins repeated slashes and resolves
  # the dots before it compares: "//%2e/.ENV" is "/.env".
  def self.clean_path(raw)
    path = CGI.unescapeURIComponent(raw.to_s).scrub.downcase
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
    shown = values.map { |value| (field == "country") ? Country.name_of(value) : value }
    shown = [shown.one? ? "an address" : "#{shown.size} addresses"] if field == "ip" && hide_ips
    shown = [*shown.first(2), "#{shown.size - 2} more"] if shown.size > 3

    "#{FIELDS.fetch(field).label} #{OPS.fetch(op)} #{shown.to_sentence(two_words_connector: " or ", last_word_connector: " or ")}"
  end

  private

  def negated? = op.in?(%w[is_not not_contains])

  def includes?(value)
    case field
    when "ip" then ranges.any? { |range| range.include?(IPAddr.new(value)) }
    when "path" then path?(self.class.clean_path(value))
    when "browser" then agent?(value)
    else values.include?(value)
    end
  end

  def ranges = @ranges ||= values.map { |value| IPAddr.new(value) }

  def path?(path)
    values.any? do |value|
      wanted = value.downcase

      case op
      when "starts_with" then path.start_with?(wanted)
      when "contains" then path.include?(wanted)
      else path == wanted
      end
    end
  end

  def agent?(name)
    text = "#{name} #{AGENTS[name]}".downcase

    values.any? { |value| text.include?(value.downcase) }
  end

  # The same checks as voodu-caddy. A path takes no glob or escape: Caddy would
  # read it as a pattern and match something else.
  def accepts?(value)
    case field
    when "ip" then self.class.address?(value)
    when "country" then Country.known?(value)
    when "method" then value.match?(/\A[A-Z]{1,20}\z/)
    when "proxy" then value == "cloudflare"
    when "path" then !value.match?(/[*?\[\]\\%{}[:space:]]/) && (op == "contains" || value.start_with?("/"))
    else value.strip.present? && value.length <= 200
    end
  end

  def complaint
    case field
    when "ip" then "is not an IP address or a range"
    when "country" then "is not a country"
    when "path" then "must start with / and cannot have spaces or * ? [ ] \\ % { }"
    else "is not valid"
    end
  end
end
