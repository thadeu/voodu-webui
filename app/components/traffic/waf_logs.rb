# frozen_string_literal: true

# Components::Traffic::WafLogs — every request of the range, one by one, with
# what the firewall did to it: who is being blocked, and who is getting through.
#
# The numbers of the page say how many. This is where somebody finds out that
# the "attack" a rule blocks is a customer, or that a scanner still passes.
#
# Search, order and pages stay in this frame, so the rest of the page does not
# load again for them. The traffic-table controller keeps them in the address of
# the page and across a change of range.
class Components::Traffic::WafLogs < Components::Base
  BLOCK = "waf_logs"

  # On a phone the rows are cards with no headings to click.
  PHONE_SORTS = [
    ["-time", "Newest first"], ["time", "Oldest first"], ["waf", "Blocked first"], ["-status", "Highest status"],
    ["-ms", "Slowest first"], ["path", "Path, A to Z"], ["host", "Host, A to Z"]
  ].freeze

  def initialize(data:)
    @data = data
    @logs = data.logs
  end

  def view_template
    render(Components::UI::SectionCard.new(title: "WAF Logs").with_action { rules_link }) do
      div(class: "flex flex-col gap-3 p-3.5 border-b border-voodu-border") do
        toggles
        search_form
        note
      end

      @logs.entries.any? ? list : nothing
    end
  end

  private

  def rules_link
    a(href: waf_path, data: {turbo_frame: "_top"}, class: "text-[12px] text-voodu-link no-underline hover:underline") { "WAF rules" }
  end

  def toggles
    render Components::Traffic::Toggles.new(
      data: @data, dimension: :waf, rows: @data.waf_results, colors: TrafficPageData::WAF.transform_values(&:last)
    )
  end

  def note
    if @logs.error
      return p(role: "alert", class: "m-0 text-[12px] text-voodu-red break-words") { "#{@logs.error}." }
    end

    p(class: "m-0 text-[11.5px] text-voodu-muted") { "Recorded requests passed too: a rule matched, and only wrote it down." }
  end

  # ── Search ──

  def search_form
    render Components::Traffic::TableToolbar.new(
      table: @logs, action: traffic_block_path(block: BLOCK), address: method(:address), frame: frame, base: @data.query, sorts: PHONE_SORTS,
      values: traffic_log_values_path(params: @data.query), placeholder: "Filter by status, path, country…", label: "Filter the logs",
      examples: ["status:>=400", "-path:/api*"]
    )
  end

  # ── Table ──

  def list
    wide_table
    phone_list
    pages
  end

  def wide_table
    table(class: "hidden vmd:table w-full table-fixed border-collapse text-[12.5px]") do
      thead do
        tr(class: "text-[11.5px] text-voodu-muted border-b border-voodu-border") do
          heading("time", "Time", days? ? "w-[165px]" : "w-[95px]")
          heading("waf", "Firewall", "w-[120px]")
          heading("rule", "Rule", "w-[14%]")
          @data.show_ips? ? heading("ip", "Client IP", "w-[16%]") : heading("country", "Country", "w-[14%]")
          heading("host", "Host", "w-[18%]")
          heading("path", "Request")
          heading("status", "Status", "w-[85px]", right: true)
          heading("ms", "Time taken", "w-[110px]", right: true)
        end
      end

      tbody { @logs.entries.each { |entry| entry_row(entry) } }
    end
  end

  def heading(column, text, width = nil, right: false)
    render Components::Traffic::SortHeading.new(
      table: @logs, column: column, text: text, address: method(:address), frame: frame, width: width, right: right
    )
  end

  def entry_row(entry)
    tr(class: "border-b border-voodu-border hover:bg-voodu-hover") do
      cell("tabular-nums text-voodu-muted") { time(entry) }
      cell { result(entry) }
      cell { entry.rule || "–" }
      cell("font-voodu-mono text-[12px]") { visitor(entry) }
      cell { filter(:host, entry.host) }

      cell("font-voodu-mono text-[12px]") do
        span(class: "text-voodu-muted") { "#{entry.http_method} " }
        filter(:path, entry.path)
      end

      cell("text-right tabular-nums") { entry.status.to_s }
      cell("text-right tabular-nums") { duration(entry) }
    end
  end

  def cell(classes = nil, &block) = td(class: tokens("px-3.5 py-2 truncate text-voodu-text-2", classes), &block)

  # An address is a filter, and so is a country when that is all there is.
  def visitor(entry)
    return filter(:country, entry.country, Country.name_of(entry.country)) unless @data.show_ips?

    span(class: "text-voodu-muted") { "#{entry.country} " } if entry.country
    entry.ip ? filter(:ip, entry.ip) : plain("IP deleted")
  end

  def filter(dimension, value, label = value)
    return plain(label.to_s) if value.blank?

    render Components::Traffic::Link.new(
      query: @data.toggle(dimension, value), title: label, class: "text-inherit no-underline hover:text-voodu-link hover:underline"
    ) { label }
  end

  # ── Phone ──

  def phone_list
    ul(class: "vmd:hidden m-0 p-0 list-none") do
      @logs.entries.each do |entry|
        li(class: "flex flex-col gap-0.5 px-3.5 py-2.5 border-b border-voodu-border text-[12px] text-voodu-muted") do
          div(class: "flex items-center justify-between gap-3") do
            span(class: "truncate font-voodu-mono text-[12.5px] text-voodu-text") { entry.path }
            result(entry)
          end

          span(class: "truncate") { "#{entry.http_method} #{entry.status} · #{duration(entry)} · #{entry.host}" }
          span(class: "truncate") { [who(entry), time(entry), entry.rule].compact.join(" · ") }
        end
      end
    end
  end

  def who(entry)
    return Country.name_of(entry.country) unless @data.show_ips?

    [entry.country, entry.ip || "IP deleted"].compact.join(" ")
  end

  # ── Shared ──

  def result(entry)
    render Components::Waf::ActionLabel.new(
      action: (entry.result == "passed") ? "allow" : entry.result, label: @data.label_for(:waf, entry.result)
    )
  end

  def days? = @data.window.span > TrafficWindow::HOUR * 12

  def time(entry) = WebTime.strftime(entry.at, days? ? "%b %-d, %H:%M:%S" : "%H:%M:%S")

  def duration(entry)
    return "–" if entry.ms.nil?

    (entry.ms >= 1000) ? "#{(entry.ms / 1000.0).round(1)} s" : "#{entry.ms.round} ms"
  end

  def nothing
    return render(Components::Traffic::Empty.new(data: @data, icon: :ShieldCheckOutline)) if @logs.search.blank?

    div(class: "flex flex-col items-center justify-center gap-1.5 px-4 py-6 min-h-[150px] text-center") do
      render Icon::MagnifyingGlassOutline.new(class: "w-5 h-5 text-voodu-muted-2", "aria-hidden": "true")
      p(class: "m-0 text-[13px] text-voodu-text-2") { @logs.error ? "The search could not be read" : "No requests match this search" }
      a(href: address(log_query: nil), data: {turbo_frame: frame}, class: "text-[12.5px] text-voodu-link no-underline hover:underline") { "Clear search" }
    end
  end

  def pages
    div(class: "-m-px") do
      render Components::UI::Pagination.new(
        page: @logs.page, total_pages: @logs.total_pages, total: @logs.total, per_page: @logs.rows_per_page,
        href: ->(page) { address(page: page) }, frame: frame, label: "requests"
      )
    end
  end

  def frame = Components::Traffic::Block.frame_id(BLOCK)

  def address(**changes) = traffic_block_path(block: BLOCK, params: {**@data.query, **@logs.query(**changes)})
end
