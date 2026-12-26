# frozen_string_literal: true

# TrafficSweep — what the Privacy Policy promises, run every few minutes.
#
#   - the address of a request goes when its window closes (24 hours by
#     default), counted from the REQUEST and not from its arrival here;
#   - the request goes after its own window, the totals after theirs;
#   - everything of a server that left this console goes with it.
#
# Deleting a row in SQLite only marks its page as free. `secure_delete` (set in
# config/database.yml) writes zeros over it, and the checkpoint below empties
# the write-ahead log, where the old page would otherwise survive.
class TrafficSweep
  POLLER_FOLDERS = Rails.root.join("storage", "poller", "traffic")

  def self.call(...) = new(...).call

  def initialize(now: Time.current, folders: POLLER_FOLDERS)
    @now = now
    @folders = Pathname.new(folders)
  end

  def call
    counts = Server.find_each.map { |server| sweep(server) }
      .push(sweep_orphans)
      .reduce { |total, one| total.merge(one) { |_, a, b| a + b } }

    checkpoint if counts.values.any?(&:positive?)
    sweep_folders

    counts
  end

  private

  def sweep(server)
    setting = TrafficSetting.of(server)
    requests = TrafficRequest.where(server_id: server.id)
    totals = [TrafficHour, TrafficDay].map { |model| model.where(server_id: server.id) }

    {
      requests: before(requests, setting.request_window).delete_all,
      ips: before(requests, setting.ip_window).with_ip.forget_ips,
      totals: totals.sum { |rows| before(rows, setting.hourly_window).delete_all }
    }
  end

  def before(rows, window) = rows.where(ts_epoch: ...(@now - window).to_i)

  def sweep_orphans
    live = Server.ids

    {
      requests: TrafficRequest.where.not(server_id: live).delete_all,
      ips: 0,
      totals: [TrafficHour, TrafficDay].sum { |model| model.where.not(server_id: live).delete_all }
    }
  end

  # SQLite refuses it inside a transaction, which is how the tests run.
  def checkpoint
    connection = TrafficRequest.connection

    connection.execute("PRAGMA wal_checkpoint(TRUNCATE)") unless connection.transaction_open?
  end

  # A digest that failed for good leaves its folder behind, addresses included.
  # No server keeps one longer than its own window, so the shortest one rules.
  def sweep_folders
    return unless @folders.directory?

    hours = Server.find_each.map { |server| TrafficSetting.of(server).ip_window }.min || 24.hours

    @folders.each_child do |folder|
      FileUtils.rm_rf(folder) if folder.mtime < @now - hours
    end
  end
end
