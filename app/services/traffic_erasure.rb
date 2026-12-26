# frozen_string_literal: true

# TrafficErasure — deletes one address, or all the traffic of a server, on both
# sides.
#
# ## Why it is not a single DELETE
#
#   1. Here, at once: whoever asked sees it gone.
#   2. On the server, by the sync job, as many times as it takes: a server that
#      is down still has the data, and the screen says so until it answers.
#   3. Here again, a few minutes after the server confirmed: the poller may have
#      read the lines just before the server deleted them.
#
# The address waits in `payload["erasures"]` until step 3 and leaves with it.
class TrafficErasure
  IP = "ip"
  ALL = "all"

  # Longer than a poller delivery takes to be written.
  SETTLE = 5.minutes

  # The address as the server writes it, or nil when it is not one.
  def self.normalize(value)
    text = value.to_s.strip
    return nil if text.include?("/")

    IPAddr.new(text).native.to_s
  rescue IPAddr::Error
    nil
  end

  def self.ask(server, kind:, ip: nil, now: Time.current)
    setting = TrafficSetting.for_update(server)

    new(setting, now: now).ask({"kind" => kind, "ip" => ip}.compact)
  end

  def initialize(setting, now: Time.current, folders: TrafficSweep::POLLER_FOLDERS)
    @setting = setting
    @now = now
    @folders = Pathname.new(folders)
  end

  def ask(erasure)
    rewrite { |pending| pending.reject { |one| same?(one, erasure) } + [erasure.merge("asked_at" => @now.utc.iso8601)] }

    erase_here(erasure, before: @now)
  end

  # Called with a server that is answering. Raises what the client raises, and
  # leaves the erasure pending for the next minute.
  def run(client)
    pending.each do |erasure|
      erasure["server_at"] ? finish(erasure) : erase_there(client, erasure)
    end
  end

  def pending = @setting.payload["erasures"] || []

  private

  def erase_there(client, erasure)
    all?(erasure) ? client.clear_traffic : client.forget_traffic_ip(erasure["ip"])

    rewrite { |list| list.map { |one| same?(one, erasure) ? one.merge("server_at" => @now.utc.iso8601) : one } }
  end

  def finish(erasure)
    confirmed_at = Time.iso8601(erasure["server_at"])
    return if confirmed_at > @now - SETTLE

    erase_folders(erasure)
    erase_here(erasure, before: confirmed_at)
    rewrite { |list| list.reject { |one| same?(one, erasure) } }
  end

  def erase_here(erasure, before:)
    requests = TrafficRequest.where(server_id: server_id)

    if all?(erasure)
      clear(requests, before)
    else
      requests.where(ip: erasure["ip"]).forget_people
    end
  end

  # What arrived after the deletion is new traffic and stays, so the hour and
  # the day in course are counted again from it.
  def clear(requests, before)
    epoch = before.to_i

    requests.where(ts_epoch: ..epoch).delete_all
    [TrafficHour, TrafficDay].each { |model| model.where(server_id: server_id, ts_epoch: ..epoch).delete_all }

    TrafficRollup.call(server_id: server_id, epochs: [epoch], keep_from: 0)
  end

  # A delivery that failed for good keeps its file. Only the ones that still
  # hold what was asked to go.
  def erase_folders(erasure)
    hashes = PollerDigest.where(server_id: server_id, type: "traffic").where.not(status: "processed").pluck(:sync_hash)

    hashes.map { |hash| @folders.join(hash) }.select(&:directory?).each do |folder|
      FileUtils.rm_rf(folder) if folder.mtime < @now - SETTLE && holds?(folder, erasure)
    end
  end

  def holds?(folder, erasure)
    return true if all?(erasure)

    needle = %("ip":#{erasure["ip"].to_json})
    file = folder.join(TrafficDigestService::NDJSON_FILE)

    file.exist? && File.foreach(file, encoding: "BINARY").any? { |line| line.include?(needle) }
  end

  def rewrite
    @setting.with_lock do
      @setting.update!(payload: @setting.payload.merge("erasures" => yield(pending)))
    end
  end

  def same?(one, other) = one.values_at("kind", "ip") == other.values_at("kind", "ip")

  def all?(erasure) = erasure["kind"] == ALL

  def server_id = @setting.server_id
end
