# frozen_string_literal: true

# Components::Traffic::Heading — the title, what it covers, and the range.
class Components::Traffic::Heading < Components::Base
  def initialize(data:)
    @data = data
  end

  def view_template
    render(
      Components::UI::PageHeader.new(title: "Traffic Analytics")
        .with_subtitle { subtitle }
        .with_actions { time }
    )
  end

  private

  def window = @data.window

  def subtitle
    p(class: "m-0 mt-1 text-[12.5px] text-voodu-muted") do
      [covered, window.label, ("updates every 30 seconds" if window.live?)].compact.join(" · ")
    end
  end

  def covered
    (@data.servers.size == 1) ? @data.servers.first.name : "All #{@data.servers.size} servers"
  end

  # The two controls of Metrics: how far back, and how fine.
  def time
    query = @data.query

    render Components::Metrics::RangePicker.new(
      range: window.key, custom: window.custom?, from_iso: query[:from], until_iso: query[:until],
      ranges: TrafficWindow::RANGES.keys, locked: locked, base_path: traffic_path, frame: TrafficController::FRAME,
      extra_params: query.except(:range, :from, :until)
    )

    render Components::Metrics::IntervalPicker.new(
      current: window.interval, options: window.intervals, base_path: traffic_path, frame: TrafficController::FRAME,
      extra_params: query.except(:interval)
    )
  end

  def locked = TrafficWindow::RANGES.values.reject { |range| @data.range_allowed?(range) }.map(&:key)
end
