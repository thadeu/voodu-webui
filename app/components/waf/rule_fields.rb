# frozen_string_literal: true

# Components::Waf::RuleFields — the form of a rule. The `waf-rule` controller
# adds and removes conditions, shows what fits the choices, and asks for the
# test again while somebody types.
class Components::Waf::RuleFields < Components::Base
  ACTIONS = {
    "block" => ["Block", "Answers 403. Your app never sees the request."],
    "slow_down" => ["Slow down", "Answers 429 above a limit for each IP."],
    "record" => ["Record", "Only marks the request in Analytics."],
    "allow" => ["Allow", "Skips the rules below. For your office or a monitor."]
  }.freeze

  LABEL = "text-[12px] text-voodu-text-2"

  def initialize(form:)
    @form = form
    @rule = form.rule
  end

  def view_template
    form(
      method: "post", action: @rule.persisted? ? waf_rule_path(id: @rule.id) : waf_rules_path,
      class: "flex flex-col gap-5 p-3.5 vmd:p-5 border border-voodu-border bg-voodu-surface min-w-0",
      data: {controller: "waf-rule", action: "input->waf-rule#changed change->waf-rule#changed"}
    ) do
      input(type: "hidden", name: "_method", value: "patch") if @rule.persisted?
      input(type: "hidden", name: "authenticity_token", value: form_authenticity_token)
      input(type: "hidden", name: "protection", value: @rule.protection) if @rule.protection

      problems if @rule.errors.any?
      name
      conditions
      hosts
      actions
      limit
      ends
      buttons
      suggestions
    end
  end

  private

  def problems
    render Components::UI::Callout.new(tone: :danger, title: "The rule was not saved") do
      ul(class: "m-0 pl-4 text-[12.5px] text-voodu-text-2 break-words") do
        @rule.errors.each { |error| li { "#{"#{error.attribute.to_s.humanize} " unless error.attribute == :when}#{error.message}".upcase_first } }
      end
    end
  end

  def name
    label(class: "flex flex-col gap-1.5") do
      span(class: LABEL) { "Name" }
      input(type: "text", name: "name", value: @rule.name, maxlength: 80, required: true, placeholder: "Admin only from Brazil", autocomplete: "off", class: tokens(input_classes, "h-10 vmd:h-9 text-[13px]"))
    end
  end

  # ── Conditions ──

  def conditions
    fieldset(class: "m-0 p-0 border-0 min-w-0") do
      legend(class: tokens(LABEL, "p-0 mb-1.5")) { "When all of these are true" }

      div(class: "flex flex-col gap-2.5", data: {waf_rule_target: "rows"}) do
        @form.conditions.each_with_index { |condition, index| condition_row(condition, index) }
      end

      template(data: {waf_rule_target: "template"}) { condition_row(blank, "INDEX") }

      button(
        type: "button", data: {action: "waf-rule#add"},
        class: "inline-flex items-center min-h-10 vmd:min-h-0 vmd:mt-2.5 text-[12.5px] text-voodu-link hover:underline cursor-pointer"
      ) { "Add condition" }

      p(class: "m-0 mt-1 text-[11.5px] text-voodu-muted") { "Separate several values with a comma. Any of them is enough." }
    end
  end

  def blank = WafCondition.new(field: "path", op: "starts_with", values: [])

  def condition_row(condition, index)
    div(class: "grid grid-cols-[1fr_1fr_40px] vmd:grid-cols-[150px_150px_minmax(0,1fr)_36px] gap-2", data: {waf_rule_target: "row"}) do
      render Components::UI::Select.new(
        name: "when[#{index}][field]", selected: condition.field, input_data: {waf_rule_target: "field"},
        options: WafCondition::FORM_FIELDS.map { |field| [field, WafCondition::FIELDS.fetch(field).label] }
      )

      div { WafCondition::FORM_FIELDS.group_by { |field| WafCondition::FIELDS.fetch(field).ops }.each { |ops, fields| comparison(condition, index, ops, fields) } }

      remove_button
      value_input(condition, index)
    end
  end

  # One select per set of comparisons. Only the one of the chosen field is
  # enabled, so only that one is sent.
  def comparison(condition, index, ops, fields)
    active = fields.include?(condition.field)

    fieldset(class: "m-0 p-0 border-0 min-w-0", hidden: !active, disabled: !active, data: {fields: fields.join(" "), waf_rule_target: "comparison"}) do
      render Components::UI::Select.new(
        name: "when[#{index}][op]", selected: (active ? condition.op : ops.first), options: ops.map { |op| [op, WafCondition::OPS.fetch(op)] }
      )
    end
  end

  def value_input(condition, index)
    input(
      type: "text", name: "when[#{index}][text]", value: @form.text_of(condition), autocomplete: "off", spellcheck: "false", autocapitalize: "off",
      "aria-label": "Value", placeholder: WafCondition::FIELDS.fetch(condition.field).hint,
      class: tokens(input_classes, "col-span-3 vmd:col-span-1 vmd:row-start-1 vmd:col-start-3 h-10 vmd:h-9 text-[13px]"), data: {waf_rule_target: "value"}
    )
  end

  def remove_button
    button(
      type: "button", "aria-label": "Remove condition", data: {action: "waf-rule#remove"},
      class: "vmd:row-start-1 vmd:col-start-4 inline-flex items-center justify-center h-9 border border-voodu-border text-voodu-muted hover:text-voodu-red cursor-pointer"
    ) { render Icon::TrashOutline.new(class: "w-3.5 h-3.5") }
  end

  def suggestions
    hints = WafCondition::FORM_FIELDS.index_with { |field| WafCondition::FIELDS.fetch(field).hint }

    span(hidden: true, data: {waf_rule_target: "hints", hints: hints.to_json})
    datalist(id: "waf-country") { Country.options.each { |_, label| option(value: label) } }
    datalist(id: "waf-method") { %w[GET POST PUT PATCH DELETE HEAD OPTIONS].each { |verb| option(value: verb) } }
  end

  # ── The rest ──

  def hosts
    div(class: "flex flex-col gap-1.5") do
      span(class: LABEL) { "Hosts" }
      render Components::UI::Select.new(name: "scope", options: @form.scope_options, selected: @form.scope)
    end
  end

  def actions
    fieldset(class: "m-0 p-0 border-0 min-w-0") do
      legend(class: tokens(LABEL, "p-0 mb-1.5")) { "Then" }
      div(class: "grid grid-cols-1 vmd:grid-cols-2 gap-2") { ACTIONS.each { |value, (label, text)| action_card(value, label, text) } }
    end
  end

  def action_card(value, label, text)
    label(
      class: "flex items-start gap-2.5 px-3 py-2.5 border border-voodu-border cursor-pointer hover:bg-voodu-hover " \
             "has-[:checked]:border-voodu-accent has-[:checked]:bg-voodu-accent-dim has-[:focus-visible]:ring-1 has-[:focus-visible]:ring-voodu-accent"
    ) do
      input(type: "radio", name: "action_name", value: value, checked: (@rule.action || "block") == value, class: "mt-0.5 accent-voodu-accent", data: {waf_rule_target: "action"})
      span(class: "min-w-0") do
        span(class: "block text-[13px] font-medium text-voodu-text") { label }
        span(class: "block mt-0.5 text-[12px] leading-relaxed text-voodu-muted") { text }
      end
    end
  end

  def limit
    fieldset(
      class: "m-0 p-0 border-0 min-w-0 flex flex-wrap items-center gap-2 text-[13px] text-voodu-text-2",
      hidden: @rule.action != "slow_down", data: {waf_rule_target: "limit"}
    ) do
      plain "Allow"
      input(type: "text", inputmode: "numeric", name: "limit_requests", value: @form.limit["requests"], "aria-label": "Requests", class: tokens(input_classes, "!w-[84px] h-10 vmd:h-9 text-[13px]"))
      plain "requests per"
      render Components::UI::Select.new(
        name: "limit_window", selected: @form.limit["window_seconds"], class: "w-[130px]", options: WafRule::WINDOWS.to_a
      )
      plain "from each IP"
    end
  end

  def ends
    div(class: "flex flex-col gap-1.5") do
      span(class: LABEL) { "Ends" }
      render Components::UI::Select.new(name: "ends", options: @form.ends_options, selected: @form.ends, class: "w-full vmd:w-[220px]")
      span(class: "text-[11.5px] text-voodu-muted") { "A block by IP should end: addresses change owner." }
    end
  end

  def buttons
    div(class: "flex flex-col vmd:flex-row gap-2") do
      submit("trial", "Save and record only", :primary, target: "trial")
      submit("now", "Save and block now", :secondary, target: "now")
      a(href: waf_path, class: "inline-flex items-center justify-center h-10 vmd:h-9 px-2 text-[12.5px] text-voodu-text-2 no-underline hover:text-voodu-text") { "Cancel" }

      # Sends the same fields to the test, into its own frame.
      button(
        type: "submit", hidden: true, tabindex: -1, formaction: test_waf_rules_path, formnovalidate: true,
        data: {waf_rule_target: "test", turbo_frame: WafRulesController::TEST_FRAME}
      ) { "Test" }
    end
  end

  def submit(value, text, variant, target:)
    render(Components::UI::Button.new(type: :submit, name: "save", value: value, variant: variant, class: "h-10 vmd:h-9", data: {waf_rule_target: target})) { text }
  end
end
