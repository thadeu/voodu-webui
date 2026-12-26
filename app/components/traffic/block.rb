# frozen_string_literal: true

# Components::Traffic::Block — the frame of one block: a placeholder with the
# final height now, the content when its own request answers.
#
# `loading: lazy` so a block below the fold is only asked for when somebody
# scrolls to it. `refresh: morph` so the 30s reload touches what changed:
# without it the map is thrown away and drawn again, which reads as a blink.
class Components::Traffic::Block < Components::Base
  LISTS = TrafficPageData::LISTS.keys.map(&:to_s).freeze

  # name => [component, height of the placeholder, its title]
  CARDS = {
    "notices" => ["Notices", nil],
    "filters" => ["FilterSelects", "h-9"],
    "kpis" => ["KpiGrid", "h-[280px] vmd:h-[148px]"],
    "responses" => ["ResponseCard", "h-[420px] vmd:h-[340px]", "Requests by response"],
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
    turbo_frame_tag(
      self.class.frame_id(@name),
      src: traffic_block_path(block: @name, params: @data.query), loading: "lazy",
      target: "_top", refresh: "morph", class: "block min-w-0 [&>section]:h-full"
    ) { placeholder if height }
  end

  private

  def height = LISTS.include?(@name) ? LIST_HEIGHT : CARDS.fetch(@name)[1]

  def title = TrafficPageData::LISTS.fetch(@name.to_sym) { CARDS.fetch(@name)[2] }

  # With its title, so a slow block already says what is coming.
  def placeholder
    div(role: "status", "aria-busy": "true", class: tokens("flex flex-col border border-voodu-border bg-voodu-surface", height)) do
      if title
        div(class: "px-3.5 py-2.5 border-b border-voodu-border text-[12px] font-semibold uppercase tracking-wider text-voodu-muted") { title }
      end

      div(class: "flex-1 m-3.5 bg-voodu-surface-2 motion-safe:animate-pulse")
      span(class: "sr-only") { "Loading" }
    end
  end
end
