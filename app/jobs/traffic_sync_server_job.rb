# frozen_string_literal: true

# TrafficSyncServerJob — one conversation with the traffic plane of one server:
#
#   1. ask how it is, and write the answer down for the screen;
#   2. send the options somebody changed here;
#   3. send the rules of the WAF, when the server does not have them;
#   4. ask for the deletions that are still due.
#
# It runs every minute and right after a save. Every failure is a state the
# operator can act on, never a retry of the queue: the next minute asks again.
class TrafficSyncServerJob < ApplicationJob
  queue_as :default

  # One conversation at a time: two would send two versions of the same thing,
  # and the older one could arrive last.
  limits_concurrency to: 1, key: ->(server_id) { server_id }, duration: 3.minutes

  # The router reloads before it answers a change. The first question gets the
  # short default instead: a server that is down is asked every minute, and the
  # same few threads evaluate the alerts.
  CHANGE_TIMEOUT = 30

  def perform(server_id)
    server = Server.find_by(id: server_id)
    return if server.nil?

    setting = TrafficSetting.for_update(server)

    return unless ask(setting, Voodu::Client.new(server))

    send_changes(setting, Voodu::Client.new(server, timeout: CHANGE_TIMEOUT))
  end

  private

  def send_changes(setting, client)
    push(setting, client)
    WafSync.new(setting).run(client)
    TrafficErasure.new(setting).run(client)
  rescue Voodu::Client::Error => e
    Rails.logger.warn("[traffic] sync of server #{setting.server_id} stopped: #{e.class}")
  end

  def ask(setting, client)
    setting.answered!(client.traffic)
    true
  rescue Voodu::Client::AuthError => e
    setting.unanswered!("no_scope", e.message)
    false
  rescue Voodu::Client::NotFoundError => e
    setting.unanswered!("unsupported", e.message)
    false
  rescue Voodu::Client::Error => e
    setting.unanswered!("unreachable", e.message)
    false
  end

  def push(setting, client)
    return unless setting.push_due?

    sent = setting.wanted
    setting.accepted!(client.put_traffic_settings(setting.desired), sent: sent)
  rescue Voodu::Client::Error => e
    setting.refused!(e.message)
  end
end
