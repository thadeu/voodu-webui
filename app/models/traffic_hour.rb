# frozen_string_literal: true

# TrafficHour — requests and bytes of one hour, per host, country and response.
# Written only by TrafficRollup.
class TrafficHour < TrafficRecord
  self.table_name = "traffic_hourly"
end
