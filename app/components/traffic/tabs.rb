# frozen_string_literal: true

# Components::Traffic::Tabs — the pages of Traffic. Who may see only the first
# one gets no tabs at all.
class Components::Traffic::Tabs < Components::Base
  # key => [label, route, capability]
  PAGES = {
    analytics: ["Analytics", :traffic_path, nil],
    settings: ["Configurations", :traffic_settings_path, :manage_traffic]
  }.freeze

  def initialize(current:)
    @current = current
  end

  def view_template
    return if pages.one?

    nav(class: "flex items-stretch gap-5 border-b border-voodu-border overflow-x-auto scrollbar-hidden", "aria-label": "Traffic") do
      pages.each { |key, (label, route, _)| tab(key, label, public_send(route)) }
    end
  end

  private

  def pages = @pages ||= PAGES.select { |_, (_, _, capability)| capability.nil? || allowed?(capability) }

  def tab(key, label, href)
    active = key == @current

    a(
      href: href, "aria-current": ("page" if active), data: {turbo_frame: "_top"},
      class: tokens(
        "inline-flex items-center min-h-10 px-0.5 -mb-px text-[13px] whitespace-nowrap no-underline border-b-2 transition-colors",
        active ? "border-voodu-accent text-voodu-text font-medium" : "border-transparent text-voodu-text-2 hover:text-voodu-text"
      )
    ) { label }
  end
end
