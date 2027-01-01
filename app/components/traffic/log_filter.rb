# frozen_string_literal: true

# Components::Traffic::LogFilter — the search of a table as tags (the WAF Logs
# and the rules of the WAF), with a menu that says what can come next: a field, a condition, a value.
#
# Nobody should have to know the syntax to use it, and who does can still type
# or paste it: `status:>=400` becomes a tag like any other.
#
# The tags are drawn here and their X is a link, so they work before the script
# lands. The log-filter controller adds the menu.
class Components::Traffic::LogFilter < Components::Base
  # table — a TableState with `filter_fields`, `terms` and `value_label`.
  # address — builds the URL of the table with some of its state changed.
  # values — the URL that says what a field can be. examples — what to type.
  def initialize(table:, action:, address:, frame:, values:, placeholder:, label:, examples:, base: {})
    @table = table
    @action = action
    @address = address
    @frame = frame
    @values = values
    @placeholder = placeholder
    @label = label
    @examples = examples
    @base = base
  end

  def view_template
    form(
      method: "get", action: @action, role: "search",
      data: {
        controller: "log-filter", turbo_frame: @frame, action: "submit->log-filter#submit",
        log_filter_fields_value: fields.to_json, log_filter_conditions_value: TrafficQueryTerms::CONDITIONS.to_json,
        log_filter_values_url_value: @values
      },
      class: "relative flex-1 min-w-0"
    ) do
      hidden_state
      bar
      menu
      button(type: "submit", class: "sr-only", tabindex: "-1") { "Search" }
    end
  end

  private

  def hidden_state
    {**@base, **@table.query.except(:log_query)}.each { |name, value| input(type: "hidden", name: name, value: value) }

    input(type: "hidden", name: "log_query", value: @table.search, data: {log_filter_target: "query"})
  end

  def bar
    div(
      data: {log_filter_target: "bar", action: "click->log-filter#focus"},
      class: tokens(
        "flex flex-wrap items-center gap-1.5 min-h-10 vmd:min-h-9 pl-2.5 pr-1 py-1 border bg-voodu-surface cursor-text",
        "focus-within:border-voodu-accent-line", @table.error ? "border-voodu-red" : "border-voodu-border"
      )
    ) do
      render Icon::FunnelOutline.new(class: "w-3.5 h-3.5 shrink-0 text-voodu-muted", "aria-hidden": "true")

      @table.terms.each { |term| tag_of(term) }
      draft
      text_box
      clear if @table.terms.any?
    end
  end

  # ── Tags ──

  def tag_of(term)
    span(
      data: {log_filter_target: "tag", text: term.text, field: term.field, condition: term.condition, values: term.values.to_json},
      class: tokens(
        "inline-flex items-stretch max-w-full h-8 vmd:h-7 text-[12px] border [&[hidden]]:hidden",
        term.error ? "border-voodu-red text-voodu-red" : "border-voodu-accent-line bg-voodu-accent-dim text-voodu-text"
      )
    ) do
      button(
        type: "button", title: term.text, "aria-label": "Change #{sentence(term)}", data: {action: "click->log-filter#edit"},
        class: "flex items-center gap-1 min-w-0 pl-2 pr-1 whitespace-nowrap cursor-pointer"
      ) { words(term) }

      a(
        href: @address.call(log_query: @table.without(term)), "aria-label": "Remove #{sentence(term)}", data: {turbo_frame: @frame},
        class: "flex items-center justify-center w-8 vmd:w-6 shrink-0 text-voodu-muted hover:text-voodu-text"
      ) { render Icon::XMarkOutline.new(class: "w-3 h-3") }
    end
  end

  def words(term)
    return span(class: "truncate font-voodu-mono text-[11.5px]") { term.text } if term.condition.nil?

    span(class: "text-voodu-muted") { "#{field_label(term.field)} #{TrafficQueryTerms::CONDITIONS.fetch(term.condition)}" }
    span(class: "truncate font-medium") { values(term) }
  end

  def sentence(term)
    return term.text if term.condition.nil?

    "#{field_label(term.field)} #{TrafficQueryTerms::CONDITIONS.fetch(term.condition)} #{values(term)}"
  end

  # A field this person may not use still has its name, on a tag that says so.
  def field_label(field)
    return "Any text" if field.nil?

    @table.filter_fields.fetch(field) { TrafficQueryTerms::FIELDS.fetch(field) }.first
  end

  def values(term) = term.values.map { |value| @table.value_label(term.field, value) }.to_sentence(two_words_connector: " or ", last_word_connector: " or ")

  # ── Text ──

  # "Status is", while its value is still to come.
  def draft
    span(
      hidden: true, data: {log_filter_target: "draft"},
      class: "inline-flex items-center h-8 vmd:h-7 px-2 text-[12px] whitespace-nowrap border border-dashed border-voodu-accent-line " \
             "text-voodu-accent-2 [&[hidden]]:hidden"
    )
  end

  def text_box
    input(
      type: "text", role: "combobox", placeholder: @table.terms.any? ? "Add a filter" : @placeholder,
      "aria-label": @label, "aria-expanded": "false", "aria-controls": "log-filter-menu", "aria-autocomplete": "list",
      maxlength: TableState::MAX_SEARCH, autocomplete: "off", autocapitalize: "off", spellcheck: "false", enterkeyhint: "done",
      data: {
        log_filter_target: "input", traffic_table_target: "search",
        action: "focus->traffic-table#hold blur->traffic-table#release focus->log-filter#open blur->log-filter#close " \
                "input->log-filter#typed keydown->log-filter#key"
      },
      class: "flex-1 min-w-[130px] h-8 vmd:h-7 px-1 bg-transparent border-0 outline-none text-voodu-text text-[16px] vmd:text-[12.5px] " \
             "placeholder:text-voodu-muted-2"
    )
  end

  def clear
    a(
      href: @address.call(log_query: nil), data: {turbo_frame: @frame},
      class: "flex items-center h-8 vmd:h-7 px-2 text-[12px] text-voodu-link no-underline hover:underline"
    ) { "Clear" }
  end

  # ── Menu ──

  def menu
    div(
      hidden: true, data: {log_filter_target: "menu"},
      class: "absolute left-0 top-[calc(100%+4px)] z-30 w-full vmd:w-[420px] border border-voodu-border-2 bg-voodu-surface shadow-2xl"
    ) do
      div(data: {log_filter_target: "title"}, class: "px-3 pt-2.5 pb-1 text-[11px] text-voodu-muted")
      div(id: "log-filter-menu", role: "listbox", data: {log_filter_target: "options"}, class: "max-h-[300px] overflow-y-auto pb-1")

      p(class: "m-0 px-3 py-2 border-t border-voodu-border text-[11px] text-voodu-muted") do
        plain "You can also type it: "

        @examples.each_with_index do |example, index|
          plain ", " if index.positive?
          code(class: "font-voodu-mono text-voodu-text-2") { example }
        end
      end
    end

    option_template
  end

  def option_template
    template(data: {log_filter_target: "option"}) do
      div(
        role: "option",
        class: "flex items-center gap-3 px-3 min-h-11 vmd:min-h-8 text-[12.5px] text-voodu-text cursor-pointer " \
               "aria-selected:bg-voodu-accent-dim aria-selected:text-voodu-accent-2"
      ) do
        span(class: "truncate", data: {part: "label"})
        span(class: "ml-auto shrink-0 text-[11.5px] text-voodu-muted tabular-nums", data: {part: "note"})
      end
    end
  end

  # What the menu offers, only the fields this person may use.
  def fields
    @table.filter_fields.map do |name, (label, kind, hint)|
      {name: name, label: label, hint: hint, conditions: TrafficQueryTerms::KINDS.fetch(kind), suggests: kind != "amount", named: kind == "named"}
    end
  end
end
