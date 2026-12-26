# frozen_string_literal: true

# Components::Traffic::Block — the frame of one block: a placeholder with the
# final height now, the content when its own request answers.
#
# `loading: lazy` so a block below the fold is only asked for when somebody
# scrolls to it. `refresh: morph` so the 30s reload touches what changed:
# without it the map is thrown away and drawn again, which reads as a blink.
class Components::Traffic::Block < Components::Base
  LISTS = TrafficPageData::LISTS.keys.map(&:to_s).freeze

  # name => [component, height of the placeholder]
  CARDS = {
    "notices" => ["Notices", nil],
    "filters" => ["FilterSelects", "h-9"],
    "kpis" => ["KpiGrid", "h-[280px] vmd:h-[148px]"],
    "responses" => ["ResponseCard", "h-[420px] vmd:h-[340px]"],
    "places" => ["Places", "h-[560px] xl:h-[440px]"],
    "hosts" => ["HostsTable", "h-[320px]"]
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
      src: traffic_block_path(block: @name, **@data.query), loading: "lazy",
      target: "_top", refresh: "morph", class: "block min-w-0"
    ) { placeholder if height }
  end

  private

  def height = LISTS.include?(@name) ? LIST_HEIGHT : CARDS.fetch(@name).last

  def placeholder
    div(role: "status", class: tokens("border border-voodu-border bg-voodu-surface motion-safe:animate-pulse", height)) do
      span(class: "sr-only") { "Loading" }
    end
  end
end
