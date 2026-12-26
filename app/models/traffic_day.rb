# frozen_string_literal: true

# TrafficDay — unique visitors of one UTC day. A NULL host, country or response
# means "any of them". Written only by TrafficRollup.
class TrafficDay < TrafficRecord
  self.table_name = "traffic_daily"
end
