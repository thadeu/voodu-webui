# frozen_string_literal: true

# Components::Waf::Latest — the last requests a rule matched.
class Components::Waf::Latest < Components::Base
  WIDE = "hidden vmd:table-cell"
  ACTIONS = WafPageData::RESULTS.invert.freeze

  def initialize(data:)
    @data = data
  end

  def view_template
    card = Components::UI::SectionCard.new(title: "Latest matches").with_action do
      a(href: traffic_path(params: {range: "24h"}), data: {turbo_frame: "_top"}, class: "text-[12px] text-voodu-link no-underline hover:underline") { "See in Analytics" }
    end

    render card do
      if @data.latest.any?
        wide_table
        phone_list
      else
        empty
      end
    end
  end

  private

  def wide_table
    table(class: "hidden vmd:table w-full table-fixed border-collapse text-[12.5px]") do
      thead do
        tr(class: "text-[11.5px] text-voodu-muted border-b border-voodu-border") do
          heading("Time", "w-[90px]")
          heading(@data.show_ips? ? "Client IP" : "Country", "w-[20%]")
          %w[Host Path Rule].each { |name| heading(name) }
          heading("Result", "w-[130px]")
        end
      end

      tbody { @data.latest.each { |match| match_row(match) } }
    end
  end

  def heading(text, classes = nil) = th(scope: "col", class: tokens("px-3.5 py-2 font-medium text-left", classes)) { text }

  def match_row(match)
    tr(class: "border-b last:border-b-0 border-voodu-border") do
      cell(time(match), "tabular-nums text-voodu-muted")
      cell(visitor(match), "font-voodu-mono text-[12px]")
      cell(match.host)
      cell(match.path, "font-voodu-mono text-[12px]")
      cell(match.rule)
      td(class: "px-3.5 py-2") { result(match) }
    end
  end

  def cell(text, classes = nil) = td(class: tokens("px-3.5 py-2 truncate text-voodu-text-2", classes)) { text }

  def phone_list
    ul(class: "vmd:hidden m-0 p-0 list-none") do
      @data.latest.each do |match|
        li(class: "flex flex-col gap-0.5 px-3.5 py-2.5 border-b last:border-b-0 border-voodu-border text-[12px] text-voodu-muted") do
          div(class: "flex items-center justify-between gap-3") do
            span(class: "truncate font-voodu-mono text-[12.5px] text-voodu-text") { match.path }
            result(match)
          end
          span(class: "truncate") { "#{visitor(match)} · #{time(match)}" }
          span(class: "truncate") { "#{match.rule} · #{match.host}" }
        end
      end
    end
  end

  def result(match) = render(Components::Waf::ActionLabel.new(action: ACTIONS.fetch(match.result), label: match.result))

  def time(match) = WebTime.strftime(match.at, "%H:%M:%S")

  def visitor(match)
    return Country.name_of(match.country) unless @data.show_ips?

    [match.country, match.ip || "IP deleted"].compact.join(" ")
  end

  def empty
    div(class: "flex flex-col items-center gap-1.5 px-4 py-10 text-center") do
      render Icon::ShieldCheckOutline.new(class: "w-5 h-5 text-voodu-muted-2", "aria-hidden": "true")
      p(class: "m-0 text-[13px] text-voodu-text-2") { "No request matched a rule in the last 24 hours" }
    end
  end
end
