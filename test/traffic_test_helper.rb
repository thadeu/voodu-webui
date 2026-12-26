# frozen_string_literal: true

# TrafficTestHelper — records requests the way the poller delivers them, so a
# test about the screen also runs through the ingest and the totals.
module TrafficTestHelper
  def clear_traffic = [TrafficRequest, TrafficHour, TrafficDay].each(&:delete_all)

  def traffic_line(id, at:, **fields)
    {
      "id" => id, "ts" => at.utc.iso8601(3), "host" => "shop.example.com", "method" => "GET", "path" => "/",
      "status" => 200, "bytes" => 100, "ms" => 12.5, "country" => "BR", "browser" => "Chrome", "os" => "macOS",
      "device" => "desktop", "visitor" => "v-#{id}", "ip" => "203.0.113.7"
    }.merge(fields.transform_keys(&:to_s)).compact
  end

  def record_traffic(server, *lines, now: Time.current)
    ingest_traffic(server, lines.map(&:to_json).join("\n"), now: now)
  end

  def ingest_traffic(server, ndjson, now: Time.current)
    TrafficDigestService.from_io(io: StringIO.new(ndjson), server_id: server.id, now: now)
  end
end
