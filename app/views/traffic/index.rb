# frozen_string_literal: true

# Traffic Analytics, the full page. See Components::Traffic::Body for what is
# inside the frame, and TrafficController for why it opens empty.
class Views::Traffic::Index < Views::Base
  def initialize(current_path:, data:, servers: [], current_server: nil)
    @current_path = current_path
    @servers = servers
    @current_server = current_server
    @data = data
  end

  def view_template
    render Components::Layouts::Dashboard.new(
      current_path: @current_path, servers: @servers, current_server: @current_server,
      breadcrumb: overview_crumbs({label: "Traffic"})
    ) do
      @servers.empty? ? render(Components::UI::NoServerState.new) : body
    end
  end

  private

  # The polling controller reloads the innermost frames, so the 30s tick
  # refreshes the blocks one by one and never the page around them.
  def body
    div(
      class: "px-3.5 vmd:px-6 py-4 vmd:py-5",
      data: {controller: "polling traffic-table", polling_interval_value: 30_000}
    ) do
      turbo_frame_tag(TrafficController::FRAME, target: "_top", **reload) do
        render Components::Traffic::Body.new(data: @data)
      end
    end
  end

  # Before the first request arrives there are no blocks inside, and the frame
  # itself is what the tick reloads. With blocks, a `src` here would only make
  # Turbo fetch the shell twice on every visit.
  def reload
    @data.ever_recorded? ? {} : {src: traffic_path(params: @data.query)}
  end
end
