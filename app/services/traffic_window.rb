# frozen_string_literal: true

# TrafficWindow — which stretch of time Traffic Analytics shows, and how it is
# cut into bars. "How far back" and "how fine" are two questions, as in Metrics.
#
# The interval never moves the window: `from` comes from the range alone, so the
# numbers of the page stay the same when somebody only asks for finer bars. The
# first bar may start before `from` and be a part of itself, like the last one.
#
# Past the days a server keeps its requests only hourly totals are left. There
# `hourly?` is true, and nothing finer than an hour can be asked for.
class TrafficWindow
  Range = Data.define(:key, :label, :span, :auto)

  # `auto` is the interval of the bars when nobody picks one.
  RANGES = [
    ["5m", "last 5 minutes", 5.minutes, "10s"],
    ["15m", "last 15 minutes", 15.minutes, "1m"],
    ["1h", "last hour", 1.hour, "1m"],
    ["6h", "last 6 hours", 6.hours, "15m"],
    ["24h", "last 24 hours", 24.hours, "1h"],
    ["7d", "last 7 days", 7.days, "6h"],
    ["30d", "last 30 days", 30.days, "1d"]
  ].to_h { |key, label, span, auto| [key, Range.new(key: key, label: label, span: span.to_i, auto: auto)] }.freeze

  DEFAULT = "1h"

  # What a plan gets instead of a range it does not have: the longest one that is
  # complete everywhere.
  LONGEST_FREE = "24h"
  CUSTOM = "custom"
  AUTO = "auto"

  INTERVALS = {
    "10s" => 10, "1m" => 60, "5m" => 300, "15m" => 900, "30m" => 1800, "1h" => 3600, "6h" => 21_600, "1d" => 86_400
  }.freeze

  # Fewer is not a chart, and more are thinner than the gap between them.
  BARS = (3..180)
  AUTO_BARS = 60

  HOUR = 3600
  DAY = 86_400

  # Distances between the labels of the time axis, and the most it can hold.
  TICKS = [60, 300, 600, 900, 1800, HOUR, 3 * HOUR, 6 * HOUR, 12 * HOUR, DAY, 2 * DAY, 7 * DAY, 14 * DAY, 30 * DAY].freeze
  MAX_TICKS = 7

  # request_days — how long the requests themselves are kept, asked only when a
  # window needs to know.
  def initialize(params, now:, retention_days:, request_days:)
    @params = params
    @now = now
    @retention_days = retention_days
    @request_days = request_days
  end

  # Free keeps three days of telemetry and shows one here: the longest window
  # that is complete on every plan.
  def self.allowed?(range, retention_days) = range.span <= DAY || range.span <= retention_days * DAY

  def key = custom? ? CUSTOM : range.key

  def custom? = custom.present?

  def label
    return range.label unless custom?

    [from, to].map { |time| WebTime.strftime(time, "%b %-d, %H:%M") }.join(" to ")
  end

  # Whether the window still moves with the clock.
  def live? = !custom?

  # ── The window ──

  def from = @from ||= custom? ? custom_from : preset_from

  def to = custom? ? custom.last : @now

  def span = custom? ? (to - from).to_i : range.span

  # An hour of patience: "7 days ago" from the picker is a few seconds older by
  # the time it gets here.
  def hourly?
    return @hourly if defined?(@hourly)

    @hourly = custom? ? custom.first < @now - @request_days.call.days - HOUR : range.span > @request_days.call * DAY
  end

  # ── The bars ──

  # What somebody picked, or "auto" when they did not or it does not fit here.
  def interval = @interval ||= intervals.include?(@params[:interval]) ? @params[:interval] : AUTO

  def intervals = @intervals ||= [AUTO, *INTERVALS.keys.select { |name| fits?(INTERVALS[name], BARS) }]

  def bucket = @bucket ||= INTERVALS.fetch((interval == AUTO) ? auto : interval)

  # When the first bar starts, at or before `from`.
  def origin = @origin ||= floor(from, bucket)

  def starts
    @starts ||= begin
      # A custom window ends before its last moment, and "now" is still running.
      last = to.to_i - (custom? ? 1 : 0)

      Array.new((last - origin.to_i) / bucket + 1) { |index| origin + index * bucket }
    end
  end

  # [position in percent, label] along the time axis.
  def ticks
    step = TICKS.find { |every| every >= bucket && (every % bucket).zero? && starts.size * bucket / every <= MAX_TICKS } || TICKS.last
    format = (step < DAY) ? "%H:%M" : {DAY => "%a %-d"}.fetch(step, "%b %-d")

    starts.each_with_index
      .select { |start, index| tick?(start, index, step) }
      .map { |start, index| [index * 100.0 / starts.size, WebTime.strftime(start, format)] }
  end

  # The name of one bar.
  def name_of(start)
    format = if bucket >= DAY
      "%b %-d"
    else
      (bucket < 60) ? "%b %-d, %H:%M:%S" : "%b %-d, %H:%M"
    end

    WebTime.strftime(start, format)
  end

  # ── The URL ──

  # Only what is not the default.
  def query
    {
      range: (key unless key == DEFAULT), from: (iso(custom.first) if custom?), until: (iso(custom.last) if custom?),
      interval: (interval unless interval == AUTO)
    }
  end

  private

  def range
    @range ||= begin
      wanted = RANGES.fetch(@params[:range].to_s, RANGES[DEFAULT])

      self.class.allowed?(wanted, @retention_days) ? wanted : RANGES[LONGEST_FREE]
    end
  end

  # [from, until], or nil for a preset and for dates that make no window.
  def custom
    return @custom if defined?(@custom)

    @custom = (custom_window if @params[:range] == CUSTOM)
  end

  def custom_window
    first, last = [@params[:from], @params[:until]].map { |text| parse(text) }
    return if first.nil? || last.nil?

    oldest = @now - ((@retention_days < 7) ? 1 : @retention_days).days
    first = [first, oldest].max
    last = [last, @now].min

    [first, last] if last - first >= 60
  end

  def parse(text)
    Time.zone.parse(text) if text.is_a?(String) && text.present?
  rescue ArgumentError
    nil
  end

  # A total is of a whole hour, so the window takes the whole of its first one.
  def custom_from = hourly? ? floor(custom.first, HOUR) : custom.first

  # The bars of `auto` decide where a preset starts: whole hours, whole days.
  def preset_from
    auto = INTERVALS.fetch(range.auto)

    floor(@now, auto) - (range.span - auto)
  end

  def auto
    return range.auto unless custom?

    INTERVALS.keys.find { |name| fits?(INTERVALS[name], 1..AUTO_BARS) } || INTERVALS.keys.last
  end

  def fits?(seconds, bars)
    return false if hourly? && seconds < HOUR

    bars.cover?(span.to_f / seconds)
  end

  # Days, and quarters of one, are of the org's own time zone, so "Monday" is
  # their Monday.
  def floor(time, seconds)
    return Time.at(time.to_i - time.to_i % seconds) if seconds < 6 * HOUR

    local = WebTime.in_zone(time)

    (local.beginning_of_day + (local.hour * HOUR / seconds) * seconds).to_time
  end

  # Round times where there are any (12:30, 12:40), and every so many bars where
  # that depends on the time zone. Not at the very end: the text would stick out.
  def tick?(start, index, step)
    return (index % (step / bucket)).zero? if step > HOUR

    (start.to_i % step).zero? && index < starts.size * 0.94
  end

  def iso(time) = time.utc.iso8601
end
