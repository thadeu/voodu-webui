# frozen_string_literal: true

# TrafficQuery — the search box of the WAF Logs, in the syntax of Elasticsearch
# (Lucene, as Kibana takes it), compiled to a parameterized SQL condition.
#
#   status:>=400 AND path:/.git*
#   waf:blocked -country:BR
#   ip:85.11.* (status:403 OR status:429)
#   status:[400 TO 499] host:"shop.example.com"
#
# Terms side by side mean AND. A word without a field is looked for in the path,
# the host, the address and the browser. AND, OR and NOT work in lower case too.
#
# DataTable::Query is the language of the panels over captured calls and logs
# (`@field like /re/`). This one is separate because the values here mean
# something: `country:Brazil`, `waf:blocked` and `rule:"Outside Brazil"` have to
# be translated, and a comparison needs to know what is a number.
#
# ## What may never happen
#
#   - A search that cannot be read shows everything: it would look like an
#     answer. `error` is set and the condition matches nothing.
#   - Text from the box inside the SQL: every value is a bind.
#   - Somebody without `read_traffic_ips` learns an address by guessing it:
#     for them the field does not exist.
class TrafficQuery
  Error = Class.new(StandardError)
  Compiled = Data.define(:sql, :binds, :error) do
    def conditions = [sql, *binds]
  end

  TEXT = {
    "path" => "path", "host" => "host", "ip" => "ip", "browser" => "browser", "os" => "os", "device" => "device",
    "method" => "http_method"
  }.freeze

  NUMBERS = {"status" => "status", "ms" => "ms", "bytes" => "bytes"}.freeze
  NAMED = %w[country waf rule server].freeze
  EVERYWHERE = %w[path host ip browser].freeze

  WAF_NAMES = {
    "blocked" => "block", "block" => "block", "slowed" => "slow_down", "slow_down" => "slow_down",
    "recorded" => "record", "record" => "record", "passed" => "passed"
  }.freeze

  UNKNOWN = "unknown"

  TOKEN = /\s*(?:
    (?<paren>[()]) | (?<and>&&) | (?<or>\|\|) | (?<not>!|-(?=\S)) |
    (?<field>[a-zA-Z_]+): | (?<range>\[[^\]]*\]) | (?<compare>[<>]=?) |
    "(?<quoted>(?:\\.|[^"\\])*)" | (?<word>(?:\\.|[^\s()"\\])+)
  )/x

  # from, to — where it stands in the text. See TrafficQueryTerms.
  Token = Data.define(:kind, :value, :from, :to)

  # A value is kept as it is written in a word: \* is a star and * is anything.
  # Between quotes nothing is special, so there every sign gets its backslash.
  def self.tokens(text)
    position = 0
    tokens = []

    until text[position..].blank?
      match = TOKEN.match(text, position)
      raise Error, "A quote is not closed" if match.nil? || match.begin(0) != position

      kind, value = match.named_captures.find { |_, found| found }
      kind = value.downcase if kind == "word" && value.match?(/\A(and|or|not)\z/i)
      value = value.gsub(/\\(.)/, '\1').gsub(/[\\*?]/) { |sign| "\\#{sign}" } if kind == "quoted"
      tokens << Token.new(kind: kind.to_sym, value: value, from: position + match[0][/\A\s*/].size, to: match.end(0))
      position = match.end(0)
    end

    tokens
  end

  # What was meant, without the backslashes.
  def self.plain(value) = value.gsub(/\\(.)/, '\1')

  def self.wild?(value) = value.gsub(/\\./, "").match?(/[*?]/)

  # rules, servers — {id => name}, only the ones this person may read.
  def initialize(text, rules: {}, servers: {}, show_ips: false)
    @text = text.to_s.strip
    @rules = rules
    @servers = servers
    @show_ips = show_ips
  end

  def compile
    return Compiled.new(sql: "1", binds: [], error: nil) if @text.empty?

    @tokens = self.class.tokens(@text)
    sql, *binds = any_of
    raise Error, "There is a ) too many" if @tokens.any?

    Compiled.new(sql: sql, binds: binds, error: nil)
  rescue Error => error
    Compiled.new(sql: "0", binds: [], error: error.message)
  end

  def fields = [*TEXT.keys, *NUMBERS.keys, *NAMED] - (@show_ips ? [] : %w[ip])

  private

  def next?(*kinds) = kinds.include?(@tokens.first&.kind)

  def next_paren?(paren) = next?(:paren) && @tokens.first.value == paren

  def take = @tokens.shift

  # ── Grammar. Each method answers [sql, *binds] ──

  # `field` is set inside the parentheses of `status:(403 OR 429)`.
  def any_of(field = nil)
    left = all_of(field)

    while next?(:or)
      take
      left = join("OR", left, all_of(field))
    end

    left
  end

  def all_of(field)
    left = one(field)

    until @tokens.empty? || next?(:or) || next_paren?(")")
      take if next?(:and)
      left = join("AND", left, one(field))
    end

    left
  end

  def one(field)
    raise Error, "Something is missing at the end" if @tokens.empty?

    if next?(:not)
      take
      sql, *binds = one(field)

      return ["NOT (#{sql})", *binds]
    end

    return group(field) if next_paren?("(")
    return value_of(field) unless next?(:field)
    raise Error, "#{field}:( ) takes values only" if field

    name = known(take.value)

    next_paren?("(") ? group(name) : value_of(name)
  end

  def group(field)
    take
    inside = any_of(field)
    raise Error, "A ( is not closed" unless next_paren?(")")

    take
    inside
  end

  def known(name)
    name = name.downcase
    return name if fields.include?(name)

    raise Error, "There is no field \"#{name}\". Use #{fields.to_sentence(last_word_connector: " or ", two_words_connector: " or ")}"
  end

  def join(word, left, right) = ["(#{left.first}) #{word} (#{right.first})", *left.drop(1), *right.drop(1)]

  # ── Values ──

  def value_of(field)
    token = take
    kind = token&.kind
    value = token&.value

    unless kind.in?(%i[word quoted range compare])
      raise Error, field ? "#{field}: needs a value" : "Something is missing before \"#{value}\""
    end

    return compared(field, value) if kind == :compare
    return between(field, value) if kind == :range

    sql, *binds = field ? matching(field, value) : anywhere(value)

    # NULL is "no", or NOT would leave out every request without that value.
    ["COALESCE(#{sql}, 0)", *binds]
  end

  def matching(field, value)
    return ["#{column(field)} IS NOT NULL"] if value == "*" && (TEXT.key?(field) || NUMBERS.key?(field))

    case field
    when "country" then country(value)
    when "waf" then waf(value)
    when "rule" then rule(value)
    when "server" then ["server_id IN (?)", named(@servers, value)]
    when *NUMBERS.keys then number(field, value)
    else text(field, value)
    end
  end

  def text(field, value)
    raise Error, "ip: takes no range. Use a * instead: ip:85.11.*" if field == "ip" && value.include?("/")
    return ["#{column(field)} IS NULL"] if value.casecmp?(UNKNOWN) && field.in?(%w[browser os])
    return ["#{column(field)} = ? COLLATE NOCASE", self.class.plain(value)] unless self.class.wild?(value)

    ["#{column(field)} LIKE ? ESCAPE '\\'", pattern(value)]
  end

  def number(field, value)
    return ["#{column(field)} BETWEEN ? AND ?", value.to_i * 100, value.to_i * 100 + 99] if value.match?(/\A[1-5]xx\z/i)
    return ["CAST(#{column(field)} AS TEXT) LIKE ? ESCAPE '\\'", pattern(value)] if value.match?(/\A[\d*?]+\z/) && value.match?(/[*?]/)

    ["#{column(field)} = ?", numeric(field, value)]
  end

  def compared(field, sign)
    raise Error, "#{sign} works with #{NUMBERS.keys.to_sentence}" unless NUMBERS.key?(field)
    raise Error, "#{field}:#{sign} needs a number" unless next?(:word)

    ["COALESCE(#{column(field)} #{sign} ?, 0)", numeric(field, take.value)]
  end

  # [400 TO 499], and * for an open end.
  def between(field, text)
    raise Error, "[ TO ] works with #{NUMBERS.keys.to_sentence}" unless NUMBERS.key?(field)

    first, last = text[/\A\[(.*)\]\z/, 1].split(/\s+TO\s+/i).map(&:strip)
    raise Error, "Write a range as #{field}:[400 TO 499]" if first.blank? || last.blank?

    bounds = [[">=", first], ["<=", last]].reject { |_, bound| bound == "*" }
    return ["#{column(field)} IS NOT NULL"] if bounds.empty?

    ["COALESCE(#{bounds.map { |sign, _| "#{column(field)} #{sign} ?" }.join(" AND ")}, 0)", *bounds.map { |_, bound| numeric(field, bound) }]
  end

  def numeric(field, value) = Float(value, exception: false) || raise(Error, "#{field}: needs a number, not \"#{value}\"")

  # By code or by name.
  def country(value)
    return ["country IS NULL"] if value.casecmp?(UNKNOWN)

    codes = Country::NAMES.select { |code, name| [code, name].any? { |text| like?(text, value) } }.keys
    raise Error, "There is no country \"#{value}\"" if codes.empty?

    ["country IN (?)", codes]
  end

  def waf(value)
    result = WAF_NAMES[value.downcase] || raise(Error, "waf: is blocked, slowed, recorded or passed")

    ["#{TrafficRequest::WAF_SQL} = ?", result]
  end

  # Every rule that matched and not only the one on the row.
  def rule(value)
    return ["(#{TrafficRequest::WAF_MATCHED})"] if value == "*"

    ids = named(@rules, value)
    return ["0"] if ids.empty?

    seen = "(',' || COALESCE(waf_rule, '') || COALESCE(waf_seen, '') || ',')"

    [Array.new(ids.size, "instr(#{seen}, ?) > 0").join(" OR "), *ids.map { |id| ",#{id}," }]
  end

  def named(names, value) = names.select { |_, name| like?(name, value) }.keys

  def like?(text, value) = text.match?(/\A#{translated(value, "*" => ".*", "?" => ".") { |sign| Regexp.escape(sign) }}\z/i)

  def anywhere(value)
    columns = (EVERYWHERE & fields).map { |field| column(field) }
    sql = columns.map { |column| "COALESCE(#{column} LIKE ? ESCAPE '\\', 0)" }
    binds = Array.new(columns.size, "%#{pattern(value)}%")

    return [sql.join(" OR "), *binds] unless value.match?(/\A[1-5]\d\d\z/)

    [[*sql, "status = ?"].join(" OR "), *binds, value.to_i]
  end

  def column(field) = TEXT[field] || NUMBERS.fetch(field)

  def pattern(value) = translated(value, "*" => "%", "?" => "_") { |sign| sign.gsub(/[\\%_]/) { |special| "\\#{special}" } }

  # Each sign of a value: a wildcard by the table, and the rest by the block.
  def translated(value, wildcards)
    value.scan(/\\.|./m).map { |sign| wildcards.fetch(sign) { yield(self.class.plain(sign)) } }.join
  end
end
