# frozen_string_literal: true

# Components::Waf::RulesCard — every rule in one card with two tabs. The ones
# somebody wrote come first: they are what people come here to change.
#
# One frame for both, so a tab, a filter or a page loads this card and nothing
# else. The traffic-table controller keeps all of it in the address of the page.
class Components::Waf::RulesCard < Components::Base
  TABS = {"rules" => "Your rules", "protections" => "Ready-made protections"}.freeze

  def self.tab_of(params) = TABS.key?(params[:tab]) ? params[:tab] : TABS.keys.first

  def initialize(data:, list:, tab:)
    @data = data
    @list = list
    @tab = tab
  end

  def view_template
    section(class: "flex flex-col min-w-0 border border-voodu-border bg-voodu-surface") do
      div(class: "flex items-center gap-3 px-3.5 border-b border-voodu-border") do
        nav(class: "flex flex-1 min-w-0 gap-5 overflow-x-auto scrollbar-hidden", "aria-label": "Rules") do
          TABS.each { |key, label| tab(key, label) }
        end

        span(class: "hidden vmd:inline shrink-0 text-[12px] text-voodu-muted") { "Matches, 24h" } if @tab == "protections"
      end

      (@tab == "protections") ? render(Components::Waf::Protections.new(data: @data, state: @list.query)) : render(Components::Waf::Rules.new(data: @data, list: @list))
    end
  end

  private

  def tab(key, label)
    active = key == @tab

    a(
      href: waf_block_path(block: "rules", params: {**@list.query, tab: (key unless key == TABS.keys.first)}.compact),
      "aria-current": ("page" if active), data: {turbo_frame: Views::Waf::Index.frame_id("rules")},
      class: tokens(
        "inline-flex items-center min-h-11 -mb-px text-[13px] whitespace-nowrap no-underline border-b-2 transition-colors",
        active ? "border-voodu-accent text-voodu-text font-medium" : "border-transparent text-voodu-text-2 hover:text-voodu-text"
      )
    ) { label }
  end
end
