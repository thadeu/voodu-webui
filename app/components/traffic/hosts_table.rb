# frozen_string_literal: true

# Components::Traffic::HostsTable — one row per host and server. On a phone only
# host, requests and errors stay: the others are one tap away, as a filter.
class Components::Traffic::HostsTable < Components::Base
  WIDE = "hidden vmd:table-cell"

  # Above this share of server errors the number turns red.
  ALARM = 0.05

  def initialize(data:)
    @data = data
  end

  def view_template
    render Components::UI::SectionCard.new(title: "Hosts") do
      rows.any? ? hosts : nothing
      more if hidden_count.positive?
    end
  end

  private

  def nothing
    p(class: "m-0 px-3.5 py-4 text-[12.5px] text-voodu-muted") { "Nothing recorded in this range." }
  end

  def hosts
    table(class: "w-full table-fixed border-collapse text-[12.5px] tabular-nums") do
      thead { head_row }
      tbody { rows.each { |row| host_row(row) } }
    end
  end

  def rows = @data.hosts.first(TrafficPageData::HOST_ROWS)

  def hidden_count = @data.hosts.size - rows.size

  def several_servers? = @data.servers.size > 1

  def head_row
    tr(class: "text-[11.5px] text-voodu-muted border-b border-voodu-border") do
      heading("Host", "w-1/2 vmd:w-[28%] text-left")
      heading("Server", "#{WIDE} text-left") if several_servers?
      heading("Requests", "text-right")
      heading("Visitors", "#{WIDE} text-right")
      heading("Top country", "#{WIDE} text-left")
      heading("Data out", "#{WIDE} text-right")
      heading("5xx", "text-right")
    end
  end

  def heading(text, classes) = th(scope: "col", class: tokens("px-3.5 py-2 font-medium", classes)) { text }

  def host_row(row)
    tr(class: tokens("border-b last:border-b-0 border-voodu-border hover:bg-voodu-hover", ("bg-voodu-accent-dim" if selected?(row)))) do
      th(scope: "row", class: "px-3.5 font-normal text-left") { host_link(row) }
      cell(row[:server], "#{WIDE} text-voodu-muted truncate") if several_servers?
      cell(@data.number(row[:requests]), "text-right text-voodu-text")
      cell(@data.number(row[:visitors]), "#{WIDE} text-right text-voodu-text-2")
      cell(row[:country], "#{WIDE} truncate text-voodu-text-2")
      cell(@data.size(row[:bytes]), "#{WIDE} text-right text-voodu-text-2")
      cell(@data.percent(row[:error_rate]), tokens("text-right", (row[:error_rate] > ALARM) ? "text-voodu-red font-semibold" : "text-voodu-text-2"))
    end
  end

  def cell(text, classes) = td(class: tokens("px-3.5 py-2", classes)) { text }

  def selected?(row) = @data.filters[:host] == row[:host]

  def host_link(row)
    render Components::Traffic::Link.new(
      query: @data.toggle(:host, row[:host]), "aria-current": ("true" if selected?(row)),
      class: "flex items-center min-h-10 vmd:min-h-9 min-w-0 text-voodu-text no-underline hover:text-voodu-link"
    ) { span(class: "truncate") { row[:host] } }
  end

  def more
    p(class: "m-0 px-3.5 py-2.5 text-[11.5px] text-voodu-muted border-t border-voodu-border") do
      "#{@data.count_label(hidden_count, "more host")}. Pick one in the Host filter."
    end
  end
end
