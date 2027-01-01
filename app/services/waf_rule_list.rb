# frozen_string_literal: true

# WafRuleList — the rules of Traffic WAF as a table: search, order and pages.
#
# The bar is the one of the WAF Logs, with the same syntax, and the fields here
# are about a rule: `action:block host:*.shop.test -state:off`.
#
# An org has 180 rules at most and they are already in memory, so nothing here
# goes to the database. Every text is the one WafPageData shows: somebody who
# may not read addresses cannot find a rule by one either.
class WafRuleList
  include TableState

  # name => [label, kind, what it is]. See TrafficQueryTerms::KINDS.
  FIELDS = {
    "name" => ["Name", "text", "What you called it"],
    "action" => ["Then", "named", "Block, slow down, record"],
    "state" => ["State", "named", "On, off, on trial"],
    "host" => ["Host", "text", "Which site it names"],
    "server" => ["Server", "named", "Where it runs"],
    "when" => ["When", "phrase", "Country, path, browser"],
    "matches" => ["Matches", "amount", "Requests in 24 hours"]
  }.freeze

  STATES = {"on" => "On", "off" => "Off", "trial" => "On trial", "ended" => "Ended"}.freeze

  ALL_HOSTS = "All hosts"

  # column => [what it compares, the direction of the first click]
  SORTS = {
    "order" => [:place_of, :asc],
    "name" => [:name_of, :asc],
    "when" => [:summary_of, :asc],
    "hosts" => [:where_of, :asc],
    "action" => [:action_of, :asc],
    "matches" => [:matches_of, :desc],
    "on" => [:off_of, :asc]
  }.freeze

  DEFAULT_SORT = "order"
  SUGGESTIONS = 30

  def initialize(data, params)
    @data = data
    @params = params
  end

  # ── What was asked ──

  def filter_fields = FIELDS

  def terms = @terms ||= TrafficQueryTerms.new(search, fields: FIELDS).map { |term| checked(term) }

  def error = terms.filter_map(&:error).first

  def value_label(field, value) = options(field).to_h.transform_keys(&:downcase).fetch(value.downcase, value)

  # ── What came back ──

  def any? = @data.rules.any?

  def total = found.size

  def rules
    column = SORTS.fetch(sorted_by).first
    sorted = found.sort_by { |rule| [sortable(send(column, rule)), place_of(rule)] }
    sorted = sorted.reverse if descending?

    sorted.slice((page - 1) * rows_per_page, rows_per_page)
  end

  # The place in which a rule is heard, from 1.
  def place_of(rule) = places.fetch(rule.id)

  # A limit on trial is counted on the stored requests, so only once.
  def matches_of(rule)
    @matches ||= {}
    @matches.fetch(rule.id) { @matches[rule.id] = @data.matches_of(rule) }
  end

  # "Up" says something only when the neighbours on the screen are the real ones.
  def in_order? = search.blank? && sort == DEFAULT_SORT

  # What a field can be, for the menu: [[value, label, rules or nil]]
  def suggestions(field, typed)
    return [] unless FIELDS.key?(field) && error.nil?

    typed = typed.to_s.strip.downcase
    counts = found.flat_map { |rule| values_of(rule, field).uniq }.tally
    choices = (FIELDS.fetch(field)[1] == "named") ? options(field) : counts.keys.sort_by(&:downcase).map { |value| [value, value] }

    choices.select { |_, label| label.downcase.include?(typed) }.first(SUGGESTIONS).map { |value, label| [value, label, counts[value].to_i] }
  end

  private

  # ── Order ──

  # Text and numbers, and what has neither goes first.
  def sortable(value) = value.is_a?(String) ? value.downcase : value.to_i

  def name_of(rule) = rule.name

  def summary_of(rule) = @data.summary(rule)

  def where_of(rule) = @data.where(rule)

  def action_of(rule) = WafRule::ACTIONS.index(rule.effective_action)

  def off_of(rule) = rule.enabled? ? 0 : 1

  def places = @places ||= @data.rules.each_with_index.to_h { |rule, index| [rule.id, index + 1] }

  # ── Search ──

  def found
    @found ||= error ? [] : @data.rules.select { |rule| terms.all? { |term| match?(rule, term) } }
  end

  # A search that cannot be read finds nothing and says why: everything would
  # look like an answer.
  def checked(term)
    return term.with(error: "#{term.text.inspect} is not a filter of this list") if term.condition.nil?

    # Nobody types the whole text of a rule, so `when:brazil` is a part of it.
    term = term.with(condition: {"is" => "contains", "is_not" => "not_contains"}.fetch(term.condition, term.condition)) if term.field == "when"

    term.with(error: wrong_value(term))
  end

  def wrong_value(term)
    label, kind, _ = FIELDS[term.field]
    return unless label

    numeric = term.values.all? { |value| value.match?(/\A\d+\z/) }
    return "#{label} needs a number" if kind == "amount" && !(numeric && term.condition.in?(%w[is is_not gte lte gt lt]))
    return "#{label} cannot be compared like that" if kind != "amount" && term.condition.in?(%w[gte lte gt lt])
    return unless kind == "named" && term.condition.in?(%w[is is_not])

    known = options(term.field).flatten.map(&:downcase)
    unknown = term.values.find { |value| known.exclude?(value.downcase) }

    "#{unknown.inspect} is not one of the choices of #{label}" if unknown
  end

  def match?(rule, term)
    base = TrafficQueryTerms::NEGATIVE.key(term.condition)
    return !match?(rule, term.with(condition: base)) if base
    return amount?(matches_of(rule), term) if term.field == "matches"

    texts = texts_of(rule, term.field).map(&:downcase)

    term.values.map(&:downcase).any? do |value|
      case term.condition
      when "is" then texts.include?(value)
      when "contains" then texts.any? { |text| text.include?(value) }
      when "starts" then texts.any? { |text| text.start_with?(value) }
      end
    end
  end

  def amount?(count, term)
    return false if count.nil?

    term.values.any? { |value| count.public_send({"is" => :==, "gte" => :>=, "lte" => :<=, "gt" => :>, "lt" => :<}.fetch(term.condition), value.to_i) }
  end

  # Without a field it is looked for in what the row says.
  def texts_of(rule, field)
    return [rule.name, summary_of(rule), where_of(rule)] if field.nil?

    values = values_of(rule, field)

    values + options(field).filter_map { |value, label| label if values.include?(value) }
  end

  def values_of(rule, field)
    case field
    when "name" then [rule.name]
    when "action" then [rule.effective_action]
    when "state" then states_of(rule)
    when "host" then hosts_of(rule)
    when "server" then @data.servers.select { |server| rule.for_server?(server) }.map(&:name)
    when "when" then [summary_of(rule)]
    else []
    end
  end

  def states_of(rule)
    [rule.enabled? ? "on" : "off", ("trial" if rule.trial?), ("ended" if rule.expired?(now: @data.now))].compact
  end

  # The ones it is for, and the ones its conditions are about.
  def hosts_of(rule)
    about = rule.conditions.select { |condition| condition.field == "host" }.flat_map(&:values)

    (rule.hosts.presence || [ALL_HOSTS]) + about
  end

  # [[value, label]] of a field with a closed list.
  def options(field)
    case field
    when "action" then Components::Waf::ActionLabel::NAMES.to_a
    when "state" then STATES.to_a
    when "server" then @data.servers.map { |server| [server.name, server.name] }
    else []
    end
  end
end
