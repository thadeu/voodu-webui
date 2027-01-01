# frozen_string_literal: true

# Traffic WAF, the full page: a shell of frames, like Traffic Analytics.
class Views::Waf::Index < Views::Base
  # name => [title, height of the placeholder]
  BLOCKS = {
    "stats" => [nil, "h-[236px] vmd:h-[118px]"],
    "rules" => ["Your rules", "h-[420px]"],
    "latest" => ["Latest matches", "h-[320px]"]
  }.freeze

  def self.frame_id(name) = "waf-#{name}"

  # table — what the card of the rules shows, from the address of the page.
  def initialize(current_path:, data:, table: {}, servers: [], current_server: nil)
    @current_path = current_path
    @servers = servers
    @current_server = current_server
    @data = data
    @table = table
  end

  def view_template
    render Components::Layouts::Dashboard.new(
      current_path: @current_path, servers: @servers, current_server: @current_server,
      breadcrumb: overview_crumbs({label: "Traffic", href: traffic_path}, {label: "WAF"})
    ) do
      @servers.empty? ? render(Components::UI::NoServerState.new) : body
    end
  end

  private

  def body
    div(class: "px-3.5 vmd:px-6 py-4 vmd:py-5 flex flex-col gap-4") do
      render Components::Waf::Heading.new(data: @data)
      render Components::Traffic::Tabs.new(current: :waf)

      state
      blocks
      foot
    end
  end

  # What the servers have now. A change usually lands in seconds, so this part
  # asks more often than the numbers.
  def state
    div(data: {controller: "polling", polling_interval_value: 4_000}) do
      turbo_frame_tag(WafController::STATUS_FRAME, target: "_top", src: waf_status_path) do
        render Components::Waf::Status.new(data: @data)
      end
    end
  end

  def blocks
    div(class: "flex flex-col gap-4", data: blocks_data) do
      BLOCKS.each do |name, (title, height)|
        render Components::Traffic::LazyFrame.new(id: self.class.frame_id(name), src: source(name), title: title, height: height)
      end
    end
  end

  def source(name) = waf_block_path(block: name, params: (name == "rules") ? @table : {})

  def blocks_data
    {
      controller: "polling traffic-table", polling_interval_value: 30_000, traffic_table_frame_value: self.class.frame_id("rules"),
      traffic_table_state_value: {tab: "rules", log_query: "", sort: WafRuleList::DEFAULT_SORT, rows: TableState::ROWS.first.to_s}.to_json
    }
  end

  def foot
    p(class: "m-0 max-w-[90ch] text-[11.5px] leading-relaxed text-voodu-muted") do
      "Certificate checks and the address of this panel are never blocked, so a rule cannot lock you out. The WAF stops " \
        "scanners and abuse. A large flood still reaches your server, so keep Cloudflare in front for that."
    end
  end
end
