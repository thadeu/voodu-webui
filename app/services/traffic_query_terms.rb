# frozen_string_literal: true

# TrafficQueryTerms — a search of the WAF Logs cut into the conditions somebody
# can read, change and take away one by one.
#
#   status:(403 OR 429) -path:/api*
#     => Status is 403 or 429 | Path does not start with /api
#
# A piece it has no words for stays one term with its own text, and so does a
# search with an OR on the outside: taking a half away would change its meaning.
class TrafficQueryTerms
  include Enumerable

  # condition — a key of CONDITIONS, or nil for a piece without words.
  # values — what was meant, without quotes and backslashes.
  Term = Data.define(:text, :field, :condition, :values, :error)

  # What the menus offer. The rest of the kinds is in FIELDS.
  CONDITIONS = {
    "is" => "is", "is_not" => "is not", "contains" => "contains", "not_contains" => "does not contain",
    "starts" => "starts with", "not_starts" => "does not start with", "gte" => "at least", "lte" => "at most",
    "gt" => "more than", "lt" => "less than"
  }.freeze

  KINDS = {
    "text" => %w[is is_not contains not_contains starts], "number" => %w[is is_not gte lte], "named" => %w[is is_not],
    "phrase" => %w[contains not_contains], "amount" => %w[gte lte is]
  }.freeze

  # name => [label, kind, what it is]
  FIELDS = {
    "status" => ["Status", "number", "200, 404, 4xx"],
    "waf" => ["Firewall", "named", "Blocked, recorded, passed"],
    "path" => ["Path", "text", "/login, /.git/config"],
    "ip" => ["Client IP", "text", "Who asked"],
    "country" => ["Country", "named", "Where from"],
    "host" => ["Host", "text", "Which site"],
    "rule" => ["Rule", "named", "Which WAF rule matched"],
    "method" => ["Method", "text", "GET, POST"],
    "browser" => ["Browser", "text", "Chrome, curl"],
    "os" => ["System", "text", "Windows, Android"],
    "device" => ["Device", "text", "Desktop, mobile, bot"],
    "server" => ["Server", "named", "Which server answered"],
    "ms" => ["Time taken", "amount", "In milliseconds"],
    "bytes" => ["Size", "amount", "In bytes"]
  }.freeze

  SIGNS = {">=" => "gte", "<=" => "lte", ">" => "gt", "<" => "lt"}.freeze

  NEGATIVE = {"is" => "is_not", "contains" => "not_contains", "starts" => "not_starts"}.freeze

  # fields — the ones of the table that is searched, as FIELDS.
  def initialize(search, fields: FIELDS)
    @search = search
    @fields = fields
  end

  def each(&block) = terms.each(&block)

  private

  def terms
    return [] if @search.blank?

    tokens = TrafficQuery.tokens(@search)
    return [unknown("(#{@search})")] if outer_or?(tokens)

    pieces(tokens).map { |piece| described(piece) }
  rescue TrafficQuery::Error
    [unknown(@search)]
  end

  def unknown(text) = Term.new(text: text, field: nil, condition: nil, values: [], error: nil)

  def outer_or?(tokens)
    depth = 0

    tokens.any? do |token|
      depth += {"(" => 1, ")" => -1}.fetch(token.value, 0) if token.kind == :paren

      token.kind == :or && depth.zero?
    end
  end

  def pieces(tokens)
    found = []
    open = nil
    depth = 0

    tokens.each do |token|
      next if token.kind == :and && depth.zero?

      (open ||= []) << token
      depth += (token.value == "(") ? 1 : -1 if token.kind == :paren
      next if depth.positive? || token.kind.in?(%i[not field compare])

      found << open
      open = nil
    end

    raise TrafficQuery::Error, "Something is missing at the end" if open

    found
  end

  def described(tokens)
    text = @search[tokens.first.from...tokens.last.to]
    negated = tokens.first.kind == :not
    tokens = tokens.drop(1) if negated
    field = tokens.shift.value.downcase if tokens.first.kind == :field
    condition, values = meaning(field, tokens)
    condition = NEGATIVE[condition] if negated && condition

    return unknown(text) if condition.nil? || (field && !@fields.key?(field))

    Term.new(text: text, field: field, condition: condition, values: values, error: nil)
  end

  # [condition, values], or nil.
  def meaning(field, tokens)
    return [SIGNS.fetch(tokens.first.value), [tokens.last.value]] if tokens.first.kind == :compare && tokens.size == 2
    return any_of(tokens) if tokens.first.kind == :paren && field
    return unless tokens.one? && tokens.first.kind.in?(%i[word quoted])

    value = tokens.first.value
    return ["contains", [TrafficQuery.plain(value)]] if field.nil?

    wildcard(value)
  end

  def wildcard(value)
    return ["is", [TrafficQuery.plain(value)]] unless TrafficQuery.wild?(value)

    [["contains", /\A\*(.+)\*\z/], ["starts", /\A(.+)\*\z/]].each do |condition, shape|
      inside = value[shape, 1]

      return [condition, [TrafficQuery.plain(inside)]] if inside && !TrafficQuery.wild?(inside)
    end

    nil
  end

  # (403 OR 429): values and nothing else.
  def any_of(tokens)
    values, words = tokens[1..-2].each_with_index.partition { |_, index| index.even? }.map { |half| half.map(&:first) }
    return unless words.all? { |token| token.kind == :or } && values.all? { |token| token.kind.in?(%i[word quoted]) }
    return if values.any? { |token| TrafficQuery.wild?(token.value) } || values.size != words.size + 1

    ["is", values.map { |token| TrafficQuery.plain(token.value) }]
  end
end
