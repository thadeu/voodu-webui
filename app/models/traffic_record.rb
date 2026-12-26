# frozen_string_literal: true

# TrafficRecord — what the three traffic tables share: a server, a moment and a
# JSON payload whose fields are generated columns.
class TrafficRecord < MetricsRecord
  self.abstract_class = true

  extend ServerScoped

  # The four families the screen counts. Anything else (a 101 upgrade, a client
  # that hung up before the answer) is "other", so the parts always add up to
  # the total shown next to them.
  RESPONSES = %w[2xx 3xx 4xx 5xx].freeze
  OTHER_RESPONSE = "other"

  scope :for_servers, ->(servers) { where(server_id: servers.map { |server| server_id_of(server) }) }

  scope :between, ->(from, to) { where(ts_epoch: from.to_i...to.to_i) }
end
