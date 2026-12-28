# frozen_string_literal: true

# TrafficWarehouse — the questions the Traffic screen asks, over two sources.
#
# Up to seven days it reads traffic_requests and every filter works. Past that
# it reads the hourly totals, which know only host, country and response: ask
# for anything else and it raises instead of quietly ignoring the filter, since
# an ignored filter is a wrong number with a right-looking label.
#
#   warehouse = TrafficWarehouse.new(server_ids: [1, 2], from:, to:, filters: {host: "clowk.in"})
#   warehouse.series(bucket: 3600)   # => [[bucket_index, "2xx", requests, bytes], …]
#   warehouse.top(:country)          # => [["BR", 120], …]
class TrafficWarehouse
  UnsupportedFilter = Class.new(ArgumentError)

  DIMENSIONS = %i[host country response path ip browser os device].freeze
  HOURLY_DIMENSIONS = %i[host country response].freeze

  UNKNOWN = TrafficRollup::UNKNOWN

  # Fields a server leaves out when it cannot tell. They still get a row, so the
  # rows of a list add up to the total above it.
  NULLABLE = %i[country browser os].freeze

  # search — [sql, *binds] of a TrafficQuery, on top of the filters.
  def initialize(server_ids:, from:, to:, filters: {}, hourly: false, search: nil)
    @server_ids = server_ids
    @from = from.to_i
    @to = to.to_i
    @filters = filters.compact_blank
    @hourly = hourly
    @search = search

    unsupported = @hourly ? @filters.keys - HOURLY_DIMENSIONS : []
    raise UnsupportedFilter, unsupported.join(", ") if unsupported.any?
  end

  # The same questions without one filter: a list shows its alternatives, not
  # only the row that is already picked.
  def without(dimension) = with(filters: @filters.except(dimension))

  def with(**changes)
    self.class.new(server_ids: @server_ids, from: @from, to: @to, filters: @filters, hourly: @hourly, search: @search, **changes)
  end

  # Requests and bytes by response, per slice of `bucket` seconds. `origin` is
  # when slice 0 starts, which may be before the window does.
  def series(bucket:, origin: @from)
    index = "(ts_epoch - #{origin.to_i}) / #{bucket.to_i}"

    rows.group(sql(index), response).pluck(sql(index), response, requests, bytes)
  end

  def requests_total = rows.pick(requests).to_i

  # Unique visitors. Over more than one day this is the sum of each day's
  # uniques: a visitor id lives for one day, by design.
  def visitors
    return days.sum(:visitors) if @hourly

    rows.distinct.count(:visitor)
  end

  def visitors_series(bucket:, origin: @from)
    return daily_visitors(bucket.to_i, origin.to_i) if @hourly

    index = "(ts_epoch - #{origin.to_i}) / #{bucket.to_i}"

    rows.group(sql(index)).distinct.count(:visitor)
  end

  # The biggest values of one dimension, as [value, requests].
  def top(dimension, limit: 8)
    column = column_of(dimension)
    scope = rows.group(column).order(sql("2 DESC"), sql("1")).limit(limit)
    scope = scope.where.not(dimension => nil) unless dimension == :response || NULLABLE.include?(dimension)

    scope.pluck(column, requests).map { |value, count| [value, count.to_i] }
  end

  # Unique visitors per value of one dimension.
  def visitors_by(dimension)
    if @hourly
      days(open: dimension).group(column_of(dimension)).sum(:visitors)
    else
      rows.group(column_of(dimension)).distinct.count(:visitor)
    end
  end

  # {result => requests}, see TrafficRequest::WAF_RESULTS. Only what a rule
  # matched is read, and the rest of the total passed.
  def waf_results
    matched = rows.waf_matched.group(sql(TrafficRequest::WAF_SQL)).count
    caught = matched.except("passed")

    {**caught, "passed" => requests_total - caught.values.sum}
  end

  # One page of requests. The ids first: ordering them needs no more than the
  # columns of the index, and the rows are read only for the page itself.
  def page(order:, limit:, offset: 0)
    ids = rows.order(sql(order)).limit(limit).offset(offset).pluck(:id)

    TrafficRequest.where(id: ids).index_by(&:id).values_at(*ids).compact
  end

  # Values of one column that contain a text, as [value, requests]. The column
  # comes from TrafficQuery::TEXT or NUMBERS, never from the URL.
  def values(column, containing: "", limit: 30)
    scope = rows.group(sql(column)).order(sql("2 DESC"), sql("1")).limit(limit)
    scope = scope.where("CAST(#{column} AS TEXT) LIKE ? ESCAPE '\\'", "%#{TrafficRequest.sanitize_sql_like(containing)}%") if containing.present?

    scope.pluck(sql(column), requests)
  end

  # One row per server and host: requests, bytes and server errors.
  def hosts(limit: 12)
    rows.group(:server_id, :host).order(sql("3 DESC"), sql("2")).limit(limit)
      .pluck(:server_id, :host, requests, bytes, errors)
      .map { |server_id, host, count, sent, failed|
        {server_id: server_id, host: host, requests: count.to_i, bytes: sent.to_i, errors: failed.to_i}
      }
  end

  # The country that asks each host the most, by [server_id, host].
  def top_countries
    rows.group(:server_id, :host, country).order(requests).pluck(:server_id, :host, country)
      .to_h { |server_id, host, code| [[server_id, host], code] }
  end

  def visitors_by_host
    return days(open: :host).group(:server_id, :host).sum(:visitors) if @hourly

    rows.group(:server_id, :host).distinct.count(:visitor)
  end

  # Whether there is anything at or before `moment`: a comparison against a
  # period with half its data missing would show a rise that never happened.
  def reaches?(moment)
    model.where(server_id: @server_ids, ts_epoch: ..moment.to_i).exists?
  end

  private

  # A bar starts at midnight in the org's time zone and a total at midnight
  # UTC: each total goes to the bar it overlaps the most.
  def daily_visitors(bucket, origin)
    index = "MAX(0, CAST(ROUND((ts_epoch - #{origin}) / #{bucket}.0) AS INTEGER))"

    days.group(sql(index)).sum(:visitors)
  end

  def model = @hourly ? TrafficHour : TrafficRequest

  def rows
    @rows ||= @filters.reduce(@search ? window.where(@search) : window) do |scope, (dimension, value)|
      narrow(scope, dimension, value)
    end
  end

  def window = model.where(server_id: @server_ids).between(@from, @to)

  def narrow(scope, dimension, value)
    return narrow_waf(scope, value) if dimension == :waf
    return scope.with_response(value) if dimension == :response && !@hourly
    return scope.where(dimension => nil) if value == UNKNOWN && NULLABLE.include?(dimension) && !@hourly

    scope.where(dimension => value)
  end

  # The few a rule caught come from their own index. "Passed" is everything but
  # those, so the big part of the read stays on the index of the filters.
  def narrow_waf(scope, value)
    results = TrafficRequest::WAF_SQL
    return scope.waf_matched.where("#{results} = ?", value) unless value == "passed"

    scope.where.not(id: window.waf_matched.where("#{results} <> 'passed'").select(:id))
  end

  # Uniques of each UTC day the window touches. `open` is the dimension the
  # caller groups by: its rows are the ones where that field is filled.
  def days(open: nil)
    scope = TrafficDay.where(server_id: @server_ids).between(@from - @from % TrafficRollup::DAY, @to)

    HOURLY_DIMENSIONS.reduce(scope) do |rows, dimension|
      value = @filters[dimension]
      next rows.where.not(dimension => nil) if dimension == open && value.nil?

      rows.where(dimension => value)
    end
  end

  def column_of(dimension)
    return response if dimension == :response
    return sql(dimension.to_s) if @hourly || NULLABLE.exclude?(dimension)

    sql("COALESCE(#{dimension}, '#{UNKNOWN}')")
  end

  def country = column_of(:country)

  def response = @hourly ? sql("response") : sql(TrafficRequest::RESPONSE_SQL)

  def requests = @hourly ? sql("SUM(requests)") : sql("COUNT(*)")

  def bytes = sql("COALESCE(SUM(bytes), 0)")

  def errors
    @hourly ? sql("SUM(CASE WHEN response = '5xx' THEN requests ELSE 0 END)") : sql("SUM(status BETWEEN 500 AND 599)")
  end

  def sql(fragment) = Arel.sql(fragment)
end
