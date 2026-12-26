# frozen_string_literal: true

# TrafficRollup — rewrites the totals of the hours and days a digest touched.
#
# Recomputed from traffic_requests every time, never added to: the poller asks
# for one second it already has, and after a restart for much more, so adding
# would count the same request twice.
#
# The one danger of recomputing is an hour whose requests are already leaving:
# past the retention only a part of them is left, and rewriting the total from
# that part would shrink history. For those windows the larger total wins.
class TrafficRollup
  HOUR = 3600
  DAY = 86_400

  UNKNOWN = "unknown"

  DIMENSIONS = %w[host country response].freeze

  # Every combination of filters the bar can ask uniques for.
  GROUPINGS = (0..DIMENSIONS.size).flat_map { |size| DIMENSIONS.combination(size).to_a }.freeze

  def self.call(...) = new(...).call

  # epochs — any moment inside each window to rewrite.
  # keep_from — requests older than this are gone or going.
  def initialize(server_id:, epochs:, keep_from:)
    @server_id = server_id
    @epochs = epochs
    @keep_from = keep_from.to_i
  end

  def call
    starts(HOUR).each { |start| rewrite(TrafficHour, start, HOUR, hours_sql, :requests) }
    starts(DAY).each { |start| rewrite(TrafficDay, start, DAY, days_sql, :visitors) }
  end

  private

  def starts(length) = @epochs.map { |epoch| epoch - epoch % length }.uniq.sort

  def rewrite(model, start, length, sql, measure)
    model.transaction do
      current = model.where(server_id: @server_id, ts_epoch: start)
      before = current.sum(measure)
      stale_ids = current.pluck(:id)

      insert(sql, start, length)

      fresh = current.where.not(id: stale_ids)
      shrank = start < @keep_from && fresh.sum(measure) < before

      shrank ? fresh.delete_all : model.where(id: stale_ids).delete_all
    end
  end

  def insert(sql, start, length)
    bound = TrafficRequest.sanitize_sql([sql, {server_id: @server_id, start: start, finish: start + length}])

    TrafficRequest.connection.execute(bound)
  end

  def hours_sql
    <<~SQL
      INSERT INTO traffic_hourly (server_id, ts_epoch, payload)
      SELECT :server_id, :start, json_object(
        'host', host, 'country', country, 'response', response,
        'requests', COUNT(*), 'bytes', SUM(bytes)
      )
      FROM (#{requests_sql})
      GROUP BY host, country, response
    SQL
  end

  def days_sql
    <<~SQL
      INSERT INTO traffic_daily (server_id, ts_epoch, payload)
      WITH seen AS MATERIALIZED (
        SELECT DISTINCT host, country, response, visitor FROM (#{requests_sql}) WHERE visitor IS NOT NULL
      )
      SELECT :server_id, :start, json_object(
        'host', host, 'country', country, 'response', response, 'visitors', visitors
      )
      FROM (#{GROUPINGS.map { |kept| uniques_sql(kept) }.join("\nUNION ALL\n")})
      WHERE visitors > 0
    SQL
  end

  def uniques_sql(kept)
    columns = DIMENSIONS.map { |name| kept.include?(name) ? name : "NULL AS #{name}" }
    grouping = kept.any? ? "GROUP BY #{kept.join(", ")}" : ""

    "SELECT #{columns.join(", ")}, COUNT(DISTINCT visitor) AS visitors FROM seen #{grouping}"
  end

  def requests_sql
    <<~SQL
      SELECT host, COALESCE(country, '#{UNKNOWN}') AS country, #{TrafficRequest::RESPONSE_SQL} AS response,
        COALESCE(bytes, 0) AS bytes, visitor
      FROM traffic_requests
      WHERE server_id = :server_id AND ts_epoch >= :start AND ts_epoch < :finish
    SQL
  end
end
