# frozen_string_literal: true

# Components::Traffic::Block — one block of Traffic Analytics, in a frame of its
# own (see LazyFrame).
class Components::Traffic::Block < Components::Base
  LISTS = TrafficPageData::LISTS.keys.map(&:to_s).freeze

  # name => [component, height of the placeholder, its title]
  CARDS = {
    "notices" => ["Notices", nil],
    "filters" => ["FilterSelects", "h-9"],
    "kpis" => ["KpiGrid", "h-[280px] vmd:h-[148px]"],
    "responses" => ["ResponseCard", "h-[420px] vmd:h-[340px]", "Requests by response"],
    "waf_logs" => ["WafLogs", "h-[720px] vmd:h-[570px]", "WAF Logs"],
    "places" => ["Places", "h-[560px] xl:h-[440px]", "Where requests come from"],
    "hosts" => ["HostsTable", "h-[320px]", "Hosts"]
  }.freeze

  LIST_HEIGHT = "h-[310px]"

  NAMES = (CARDS.keys + LISTS).freeze

  def self.frame_id(name) = "traffic-#{name}"

  def self.content(name, data)
    return Components::Traffic::ListCard.new(data: data, dimension: name.to_sym) if LISTS.include?(name)

    Components::Traffic.const_get(CARDS.fetch(name).first).new(data: data)
  end

  def initialize(name:, data:)
    @name = name
    @data = data
  end

  def view_template
    render Components::Traffic::LazyFrame.new(
      id: self.class.frame_id(@name), src: traffic_block_path(block: @name, params: query), title: title, height: height
    )
  end

  private

  # Only the table has a state besides the filters.
  def query = (@name == "waf_logs") ? {**@data.query, **@data.logs.query} : @data.query

  def height = LISTS.include?(@name) ? LIST_HEIGHT : CARDS.fetch(@name)[1]

  def title = TrafficPageData::LISTS.fetch(@name.to_sym) { CARDS.fetch(@name)[2] }
end
