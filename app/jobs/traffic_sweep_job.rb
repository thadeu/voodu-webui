# frozen_string_literal: true

# TrafficSweepJob — see TrafficSweep. Every 5 minutes, which is also the most
# an address can outlive its window.
class TrafficSweepJob < ApplicationJob
  queue_as :default

  def perform = TrafficSweep.call
end
