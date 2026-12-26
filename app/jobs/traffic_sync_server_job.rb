# frozen_string_literal: true

# TrafficSyncServerJob — asks one server how its traffic plane is and writes
# the answer down, so the screen never has to ask by itself.
#
# Every failure is a state the operator can act on, never a retry: the next
# minute asks again.
class TrafficSyncServerJob < ApplicationJob
  queue_as :default

  def perform(server_id)
    server = Server.find_by(id: server_id)
    return if server.nil?

    sync(server, Voodu::Client.new(server))
  end

  # The testable core; `client` is injected.
  def sync(server, client)
    setting = TrafficSetting.of(server)

    setting.answered!(client.traffic)
  rescue Voodu::Client::AuthError => e
    setting.unanswered!("no_scope", e.message)
  rescue Voodu::Client::NotFoundError => e
    setting.unanswered!("unsupported", e.message)
  rescue Voodu::Client::Error => e
    setting.unanswered!("unreachable", e.message)
  end
end
