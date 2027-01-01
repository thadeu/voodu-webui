# frozen_string_literal: true

# Components::Waf::Rules — the rules somebody wrote, as a table to search, sort
# and page through. It opens in the order in which they are heard.
class Components::Waf::Rules < Components::Base
  # column => [heading, width, right]
  COLUMNS = {
    "order" => ["#", "w-[64px]"],
    "name" => ["Rule", "w-[24%]"],
    "when" => ["When", nil],
    "hosts" => ["Hosts", "w-[16%]"],
    "action" => ["Then", "w-[130px]"],
    "matches" => ["Matches", "w-[110px]", true],
    "on" => ["On", "w-[78px]", true]
  }.freeze

  PHONE_SORTS = [
    ["order", "In order"], ["-matches", "Most matches first"], ["matches", "Fewest matches first"], ["name", "Name, A to Z"],
    ["action", "By what they do"], ["on", "On first"], ["-on", "Off first"]
  ].freeze

  def initialize(data:, list:)
    @data = data
    @list = list
  end

  def view_template
    return empty unless @list.any?

    toolbar
    @list.total.zero? ? nothing : table_of_rules
  end

  private

  def toolbar
    div(class: "flex flex-col gap-3 p-3.5 border-b border-voodu-border") do
      render Components::Traffic::TableToolbar.new(
        table: @list, action: waf_block_path(block: "rules"), address: method(:address), frame: frame, sorts: PHONE_SORTS,
        values: waf_rule_values_path, placeholder: "Filter by name, host, state…", label: "Filter the rules",
        examples: ["state:off", "matches:0", "-action:record"]
      )

      if @list.error
        p(role: "alert", class: "m-0 text-[12px] text-voodu-red break-words") { "#{@list.error}." }
      else
        p(class: "m-0 text-[12px] text-voodu-muted") { explanation }
      end
    end
  end

  def explanation
    text = "Checked in the order of the numbers, before the ready-made ones. The first one that allows or blocks decides."

    (reorderable? && !@list.in_order?) ? "#{text} To move a rule, clear the filter and sort by #." : text
  end

  def table_of_rules
    table(class: "hidden vmd:table w-full table-fixed border-collapse text-[12.5px]") do
      thead do
        tr(class: "text-[11.5px] text-voodu-muted border-b border-voodu-border") do
          COLUMNS.each { |column, (text, width, right)| heading(column, text, width, right) }
        end
      end

      tbody { @list.rules.each { |rule| rule_row(rule) } }
    end

    ul(class: "vmd:hidden m-0 p-0 list-none") { @list.rules.each { |rule| rule_item(rule) } }

    pages
  end

  def heading(column, text, width, right)
    render Components::Traffic::SortHeading.new(
      table: @list, column: column, text: text, address: method(:address), frame: frame, width: width, right: right || false
    )
  end

  def pages
    div(class: "-m-px") do
      render Components::UI::Pagination.new(
        page: @list.page, total_pages: @list.total_pages, total: @list.total, per_page: @list.rows_per_page,
        href: ->(page) { address(page: page) }, frame: frame, label: "rules"
      )
    end
  end

  def frame = Views::Waf::Index.frame_id("rules")

  def address(**changes) = waf_block_path(block: "rules", params: @list.query(**changes))

  # Where a change of one rule comes back to.
  def here = @list.query(page: (@list.page if @list.page > 1))

  # On a phone six columns leave no room for any of them.
  def rule_item(rule)
    li(class: tokens("px-3.5 py-2 border-b last:border-b-0 border-voodu-border", ("opacity-60" unless rule.enabled?))) do
      div(class: "flex items-center gap-2") do
        place(rule)
        div(class: "flex-1 min-w-0") { name(rule) }
        order(rule) if reorder?
        switch(rule)
      end

      div(class: "flex flex-col gap-1 text-[12px] leading-relaxed text-voodu-muted break-words") do
        note(rule)
        span { "#{@data.summary(rule)} · #{@data.where(rule)}" }

        div(class: "flex flex-wrap items-center gap-x-3 min-h-8") do
          decision(rule)
          span(class: "ml-auto tabular-nums") { "#{@data.number(@list.matches_of(rule))} in 24h" }
        end
      end
    end
  end

  def rule_row(rule)
    tr(class: tokens("border-b last:border-b-0 border-voodu-border align-top", ("opacity-60" unless rule.enabled?))) do
      td(class: "px-3.5 py-2.5") { place(rule) }
      th(scope: "row", class: "px-3.5 py-2.5 font-normal text-left") { who(rule) }
      td(class: "px-3.5 py-2.5 text-voodu-text-2 break-words") { @data.summary(rule) }
      td(class: "px-3.5 py-2.5 text-voodu-text-2 break-words") { @data.where(rule) }
      td(class: "px-3.5 py-2.5") { decision(rule) }
      td(class: "px-3.5 py-2.5 text-right tabular-nums text-voodu-text-2") { @data.number(@list.matches_of(rule)) }
      td(class: "px-3.5 py-0.5 text-right") { switch(rule) }
    end
  end

  def who(rule)
    div(class: "flex items-start gap-1.5") do
      div(class: "flex-1 min-w-0") do
        name(rule)
        note(rule)
      end

      order(rule) if reorder?
    end
  end

  def place(rule) = span(class: "text-[12px] tabular-nums text-voodu-muted") { @list.place_of(rule).to_s }

  def reorderable? = @data.manage? && @data.rules.many?

  def reorder? = reorderable? && @list.in_order?

  def name(rule)
    return span(class: "text-voodu-text break-words") { rule.name } unless @data.manage?

    a(
      href: edit_waf_rule_path(id: rule.id), data: {turbo_frame: "_top"},
      class: "group/edit inline-flex items-center gap-2 min-h-10 vmd:min-h-0 max-w-full text-voodu-text no-underline"
    ) do
      span(class: "min-w-0 break-words") { rule.name }
      render Components::Waf::EditHint.new
    end
  end

  def note(rule)
    text, urgent = @data.note_of(rule)

    div(class: tokens("text-[11.5px]", urgent ? "text-voodu-amber" : "text-voodu-muted")) { text } if text
  end

  def decision(rule)
    render Components::Waf::ActionLabel.new(action: rule.effective_action)
    render Components::Waf::TrialButton.new(rule: rule) if rule.trial? && rule.enabled? && @data.manage?
  end

  # The neighbour may be on another page, so this asks for the real place.
  def order(rule)
    place = @list.place_of(rule)

    div(class: "flex shrink-0") do
      move(rule, "up", :ChevronUpOutline) if place > 1
      move(rule, "down", :ChevronDownOutline) if place < @data.rules.size
    end
  end

  def move(rule, to, icon)
    form(method: "post", action: move_waf_rule_path(id: rule.id, params: here), data: {turbo_frame: frame}) do
      input(type: "hidden", name: "_method", value: "patch")
      input(type: "hidden", name: "authenticity_token", value: form_authenticity_token)
      input(type: "hidden", name: "to", value: to)
      button(
        type: "submit", "aria-label": "Move #{rule.name} #{to}",
        class: "inline-flex items-center justify-center w-9 h-10 vmd:w-6 vmd:h-6 text-voodu-muted hover:text-voodu-text cursor-pointer"
      ) { render Icon.const_get(icon).new(class: "w-3.5 h-3.5") }
    end
  end

  def switch(rule)
    render Components::Waf::RuleSwitch.new(
      name: rule.name, href: toggle_waf_rule_path(id: rule.id, params: here), on: rule.enabled?, manage: @data.manage?
    )
  end

  def nothing
    div(class: "flex flex-col items-center justify-center gap-1.5 px-4 py-6 min-h-[150px] text-center") do
      render Icon::MagnifyingGlassOutline.new(class: "w-5 h-5 text-voodu-muted-2", "aria-hidden": "true")
      p(class: "m-0 text-[13px] text-voodu-text-2") { @list.error ? "The filter could not be read" : "No rules match this filter" }
      a(href: address(log_query: nil), data: {turbo_frame: frame}, class: "inline-flex items-center min-h-10 vmd:min-h-0 text-[12.5px] text-voodu-link no-underline hover:underline") { "Clear filter" }
    end
  end

  def empty
    div(class: "flex flex-col items-center gap-1.5 px-4 py-10 text-center") do
      render Icon::ShieldCheckOutline.new(class: "w-5 h-5 text-voodu-muted-2", "aria-hidden": "true")
      p(class: "m-0 text-[13px] text-voodu-text-2") { "No rules yet" }
      p(class: "m-0 max-w-[46ch] text-[12.5px] text-voodu-muted") do
        "Write one here, or filter Traffic Analytics by what bothers you and create it from there."
      end
      if @data.manage?
        a(href: new_waf_rule_path, data: {turbo_frame: "_top"}, class: "inline-flex items-center min-h-10 vmd:min-h-0 text-[12.5px] text-voodu-link no-underline hover:underline") { "New rule" }
      end
    end
  end
end
