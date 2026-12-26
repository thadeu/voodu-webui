# frozen_string_literal: true

# TrafficSyncOrchestratorJob — every minute, one TrafficSyncServerJob per
# server. Every server and not only the ones that collect: "this server cannot
# collect yet, and here is the step" is one of the answers the screen needs.
class TrafficSyncOrchestratorJob < ApplicationJob
  queue_as :default

  def perform
    Server.find_each { |server| TrafficSyncServerJob.perform_later(server.id) }
  end
end
