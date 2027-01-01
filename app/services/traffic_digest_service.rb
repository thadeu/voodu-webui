# frozen_string_literal: true

# TrafficDigestService — persist layer for the poller's traffic stream.
#
# The Go binary streams `/api/pat/v1/traffic/dump` and writes the NDJSON to
# `storage/poller/traffic/<sync_hash>/data.ndjson`; PollerDigestJob hands the
# folder here. The same line may come twice (the poller overlaps on purpose),
# so a request is an upsert by its id and the totals are recomputed.
#
# Two things never enter the warehouse: a request older than the operator
# keeps, and the address of one older than the IP window. The use of this console
# stays out too, unless somebody wants it (TrafficConsoleVisit). The server already
# removes both; a digest that waited in the queue is why it is checked again.
class TrafficDigestService
  BATCH_SIZE = 500
  NDJSON_FILE = "data.ndjson"

  def self.from_folder(folder_path:, server_id:)
    ndjson = Pathname.new(folder_path).join(NDJSON_FILE)
    return 0 unless File.exist?(ndjson)

    File.open(ndjson, "r:UTF-8") { |io| from_io(io: io, server_id: server_id) }
  end

  def self.from_io(io:, server_id:, now: Time.current)
    server = Server.find_by(id: server_id)
    return 0 if server.nil?

    new(server, now: now).ingest(io)
  end

  def initialize(server, now: Time.current)
    @server = server

    setting = TrafficSetting.of(server)
    @keep_from = now - setting.request_window
    @ip_from = now - setting.ip_window
    @console = TrafficConsoleVisit.new(server.org) if setting.options["ignore_console"]
  end

  def ingest(io)
    epochs = Set.new
    total = 0

    io.each_line.lazy.filter_map { |line| parse(line) }.each_slice(BATCH_SIZE) do |rows|
      unique = rows.index_by { |row| row[:request_id] }.values

      TrafficRequest.upsert_all(
        unique, unique_by: %i[server_id request_id], update_only: %i[ts_iso payload], record_timestamps: false
      )

      epochs.merge(unique.map { |row| Time.iso8601(row[:ts_iso]).to_i })
      total += unique.size
    end

    TrafficRollup.call(server_id: @server.id, epochs: epochs, keep_from: @keep_from)
    total
  end

  private

  def parse(line)
    record = JSON.parse(line.scrub)
    return nil unless record.is_a?(Hash)
    return nil if record.values_at("id", "ts", "host", "status").any?(&:blank?)
    return nil if @console&.include?(record)

    at = Time.iso8601(record["ts"])
    return nil if at < @keep_from

    record.delete("ip") if at < @ip_from

    {server_id: @server.id, request_id: record["id"], ts_iso: record["ts"], payload: record.to_json}
  rescue JSON::ParserError, ArgumentError
    nil
  end
end
