# frozen_string_literal: true

# TrafficLogs — the WAF Logs table: search, order and page over the requests of
# the window the page shows.
#
# All three run in the database, over every request of the range. Sorting only
# the rows on the screen would call the slowest of ten "the slowest".
#
# The state of the table lives in the URL beside the filters, under names of its
# own, and `query` is what has to travel with a link to keep it.
class TrafficLogs
  include TableState

  Entry = Data.define(:at, :country, :ip, :http_method, :host, :path, :status, :ms, :result, :rule)

  # column => [SQL, the direction of the first click]. Nothing from the URL ever
  # gets into the SQL but through here.
  SORTS = {
    "time" => ["ts_epoch", :desc],
    "waf" => ["CASE #{TrafficRequest::WAF_SQL} WHEN 'block' THEN 0 WHEN 'slow_down' THEN 1 WHEN 'record' THEN 2 ELSE 3 END", :asc],
    "rule" => [nil, :asc],
    "ip" => ["ip", :asc],
    "country" => ["country", :asc],
    "host" => ["host", :asc],
    "path" => ["path", :asc],
    "status" => ["status", :desc],
    "ms" => ["ms", :desc]
  }.freeze

  DEFAULT_SORT = "-time"

  # waf — the WafPageData that names the rules this person may read.
  def initialize(warehouse, params, servers:, waf: nil, show_ips: false, result: nil)
    @warehouse = warehouse
    @params = params
    @servers = servers
    @waf = waf
    @show_ips = show_ips
    @result = result
  end

  # ── What was asked ──

  def error = compiled.error

  def fields = parser(search).fields

  def filter_fields = TrafficQueryTerms::FIELDS.select { |name, _| name.in?(fields) }

  # A value as a tag shows it.
  def value_label(field, value)
    return "Unknown" if value.casecmp?(TrafficQuery::UNKNOWN)

    case field
    when "country" then Country.known?(value.upcase) ? Country.name_of(value) : value
    when "waf" then TrafficPageData::WAF[TrafficQuery::WAF_NAMES[value.downcase]]&.first || value
    when "ms" then "#{value} ms"
    else value
    end
  end

  # The search as the tags people see: one per condition.
  def terms
    @terms ||= TrafficQueryTerms.new(search).map { |term| term.with(error: parser(term.text).compile.error) }
  end

  # ── What came back ──

  # {result => requests} in this window and for this search, so the numbers above
  # the table are always about the table.
  def results = @results ||= @warehouse ? searched.without(:waf).waf_results : {}

  def total = @result ? results[@result].to_i : results.values.sum

  def entries
    return [] if total.zero?

    @entries ||= searched.page(order: order, limit: rows_per_page, offset: (page - 1) * rows_per_page).map do |request|
      Entry.new(
        at: Time.at(request.ts_epoch), country: request.country, ip: (request.ip if @show_ips), http_method: request.http_method,
        host: request.host, path: request.path, status: request.status, ms: request.ms, result: request.waf_result,
        rule: @waf&.rule_name(request)
      )
    end
  end

  # What a field can be, for the autocomplete: the values these requests have,
  # the most frequent first. [[value, label, requests or nil]]
  def suggestions(field, typed)
    return [] if @warehouse.nil? || fields.exclude?(field)

    typed = typed.to_s.strip.first(MAX_SEARCH)

    case field
    when "waf" then named(TrafficPageData::WAF.map { |value, (label, _)| [label.split.first.downcase, label, results[value].to_i] }, typed)
    when "rule" then named(rule_names.values.sort_by(&:downcase).map { |name| [name, name, nil] }, typed)
    when "server" then named(@servers.map { |server| [server.name, server.name, nil] }, typed)
    when "country" then named(countries, typed)
    when "ms", "bytes" then []
    else values(field, typed)
    end
  end

  private

  SUGGESTIONS = 30

  def named(options, typed) = options.select { |_, label, _| label.downcase.include?(typed.downcase) }.first(SUGGESTIONS)

  # The ones with requests, and then the rest of the world with none: who looks
  # for Brazil and finds no line reads it as "not supported".
  def countries
    seen = searched.top(:country, limit: 300).map { |code, count|
      (code == TrafficWarehouse::UNKNOWN) ? [TrafficQuery::UNKNOWN, "Unknown", count] : [code, Country.name_of(code), count]
    }

    seen + Country.options.reject { |code, _| seen.any? { |other, _| other == code } }.map { |code, name| [code, name, 0] }
  end

  def values(field, typed)
    searched.values(TrafficQuery::TEXT[field] || field, containing: typed, limit: SUGGESTIONS)
      .map { |value, count| value.nil? ? [TrafficQuery::UNKNOWN, "Unknown", count] : [value.to_s, value.to_s, count] }
  end

  def sortable?(column) = super && (column != "ip" || @show_ips)

  def searched = @searched ||= @warehouse.with(search: (compiled.conditions if search.present?))

  def compiled = @compiled ||= parser(search).compile

  def parser(text)
    TrafficQuery.new(text, rules: rule_names, servers: @servers.to_h { |server| [server.id, server.name] }, show_ips: @show_ips)
  end

  def rule_names = @waf ? @waf.rule_names : {}

  # What has no value goes last in both directions, and the newest first among
  # equals.
  def order
    column = (sorted_by == "rule") ? rule_order : SORTS.fetch(sorted_by).first

    "#{column} #{descending? ? "DESC" : "ASC"} NULLS LAST, ts_epoch DESC, id DESC"
  end

  # By the name on the screen, and the table only has the id.
  def rule_order
    ids = rule_names.sort_by { |_, name| name.downcase }.map(&:first)
    return "NULL" if ids.empty?

    places = ids.each_with_index.map { |id, index| "WHEN #{TrafficRequest.connection.quote(id)} THEN #{index}" }

    "CASE #{TrafficRequest::RULE_SQL} #{places.join(" ")} END"
  end
end
