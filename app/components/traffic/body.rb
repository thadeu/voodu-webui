# frozen_string_literal: true

# Components::Traffic::Body — the shell: heading, active filters, and one
# Components::Traffic::Block per part. Shared by the full page and by the frame a
# filter replaces, so the two can never render different things.
class Components::Traffic::Body < Components::Base
  def initialize(data:)
    @data = data
  end

  def view_template
    div(class: "flex flex-col gap-4") do
      render Components::Traffic::Heading.new(data: @data)
      render Components::Traffic::Tabs.new(current: :analytics)

      @data.ever_recorded? ? blocks : getting_started
    end
  end

  private

  def getting_started
    render Components::Traffic::Notices.new(data: @data)
    render Components::Traffic::GettingStarted.new
  end

  def blocks
    block("notices")
    render Components::Traffic::FilterBar.new(data: @data)

    block("kpis")
    block("responses")
    block("waf_logs") unless @data.hourly?
    block("places")
    block("hosts")
    @data.hourly? ? totals_only : lists
    foot
  end

  def block(name) = render(Components::Traffic::Block.new(name: name, data: @data))

  def lists
    wide, narrow = @data.list_dimensions.partition { |dimension| dimension.in?(%i[path ip]) }

    div(class: tokens("grid grid-cols-1 gap-4", ("vmd:grid-cols-2" if wide.size == 2))) { wide.each { |name| block(name.to_s) } }
    div(class: "grid grid-cols-1 vmd:grid-cols-3 gap-4") { narrow.each { |name| block(name.to_s) } }
  end

  def totals_only
    render Components::UI::Callout.new(tone: :neutral) do
      p(class: "m-0 text-[12.5px] leading-relaxed text-voodu-text-2") do
        "Requests, paths, addresses, browsers and devices are kept for #{@data.request_days} days. Pick a shorter range to see them."
      end
    end
  end

  def foot
    p(class: "m-0 text-[11.5px] leading-relaxed text-voodu-muted") do
      plain(@data.stores_ips? ? "Client IPs are deleted #{@data.ip_hours} #{"hour".pluralize(@data.ip_hours)} after the request. " : "Client IPs are not stored. ")
      a(href: "https://db-ip.com", target: "_blank", rel: "noopener", class: "text-voodu-link hover:underline") { "IP geolocation by DB-IP" }
    end
  end
end
