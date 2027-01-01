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

  # handle, field, comparison, [value], remove. On a phone the value goes below.
  ROW_COLUMNS = "grid-cols-[20px_1fr_1fr_40px] vmd:grid-cols-[20px_130px_180px_minmax(0,1fr)_36px]"

  def initialize(form:)
    @form = form
    @rule = form.rule
  end

  def view_template
    form(
      method: "post", action: @rule.persisted? ? waf_rule_path(id: @rule.id) : waf_rules_path,
      class: "group/rule flex flex-col gap-5 p-3.5 vmd:p-5 border border-voodu-border bg-voodu-surface min-w-0",
      data: Components::UI::UnsavedChanges.form_data(
        changed: @rule.errors.any?, controller: "waf-rule", action: "input->waf-rule#changed change->waf-rule#changed"
      )
    ) do
      input(type: "hidden", name: "_method", value: "patch") if @rule.persisted?
      input(type: "hidden", name: "authenticity_token", value: form_authenticity_token)
      input(type: "hidden", name: "protection", value: @rule.protection) if @rule.protection

      problems if @rule.errors.any?
      name
      conditions
      where
      actions
      limit
      ends
      field_data
      buttons
      test_button

      render Components::UI::UnsavedChanges.new(save: false)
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

      div(class: "flex flex-col gap-2.5", data: {controller: "sort-rows", waf_rule_target: "rows"}) do
        @form.conditions.each_with_index { |condition, index| condition_row(condition, index) }
      end

      template(data: {waf_rule_target: "template"}) { condition_row(blank, "INDEX") }

      button(
        type: "button", data: {action: "waf-rule#add"},
        class: "inline-flex items-center min-h-10 vmd:min-h-0 vmd:mt-2.5 text-[12.5px] text-voodu-link hover:underline cursor-pointer"
      ) { "Add condition" }

      p(class: "m-0 mt-1 text-[11.5px] leading-relaxed text-voodu-muted") do
        "Pick several values, or separate them with a comma. Any of them is enough. *.example.com is example.com and every host " \
          "under it. A regex is one pattern, and it ignores case."
      end
    end
  end

  def blank = WafCondition.new(field: "path", op: "starts_with", values: [])

  def condition_row(condition, index)
    div(class: tokens("group/row grid gap-2", ROW_COLUMNS), data: {waf_rule_target: "row"}) do
      handle

      render Components::UI::Select.new(
        name: "when[#{index}][field]", selected: condition.field, input_data: {waf_rule_target: "field"},
        options: WafCondition::FORM_FIELDS.map { |field| [field, WafCondition::FIELDS.fetch(field).label] }
      )

      div { WafCondition::FORM_FIELDS.each { |field| comparison(condition, index, field) } }

      remove_button
      value_input(condition, index)
    end
  end

  # One row alone has no order.
  def handle
    button(
      type: "button", "aria-label": "Move condition. Use the arrow keys, or drag it.", title: "Drag to reorder",
      data: {sort_rows_handle: true, action: "keydown->sort-rows#key"},
      class: "group-only/row:invisible inline-flex items-center justify-center h-9 text-voodu-muted-2 hover:text-voodu-text " \
             "cursor-grab active:cursor-grabbing touch-none"
    ) { render Icon::Bars2Outline.new(class: "w-4 h-4") }
  end

  # One select per field, each with its own first choice. Only the one of the
  # chosen field is enabled, so only that one is sent.
  def comparison(condition, index, name)
    active = name == condition.field
    field = WafCondition::FIELDS.fetch(name)

    fieldset(class: "m-0 p-0 border-0 min-w-0", hidden: !active, disabled: !active, data: {field: name, waf_rule_target: "comparison"}) do
      render Components::UI::Select.new(
        name: "when[#{index}][op]", selected: (active ? condition.op : field.first_op), input_data: {waf_rule_target: "op"},
        options: field.ops.map { |op| [op, WafCondition::OPS.fetch(op)] }
      )
    end
  end

  # A closed list is picked, anything else is typed. The text field is always
  # there; `waf-rule` puts the list of the chosen field over it.
  def value_input(condition, index)
    picked = WafRuleForm.picked?(condition)

    div(class: "col-start-2 col-span-3 vmd:col-span-1 vmd:row-start-1 vmd:col-start-4 min-w-0", data: {waf_rule_target: "slot"}) do
      input(
        type: "text", name: "when[#{index}][text]", value: (@form.text_of(condition) unless picked), hidden: picked, disabled: picked,
        autocomplete: "off", spellcheck: "false", autocapitalize: "off",
        "aria-label": "Value", placeholder: hint_of(condition),
        class: tokens(input_classes, "h-10 vmd:h-9 text-[13px]"), data: {waf_rule_target: "value"}
      )

      picker(condition.field, index, condition.values) if picked
    end
  end

  def hint_of(condition)
    field = WafCondition::FIELDS.fetch(condition.field)

    (WafCondition.base_of(condition.op) == "matches") ? field.pattern : field.hint
  end

  def picker(field, index, values = [])
    label = WafCondition::FIELDS.fetch(field).label.downcase

    div(data: {picker: field}) do
      render Components::UI::Multiselect.new(
        name: "when[#{index}][picks][]", selected: values, filterable: true, list_names: true, empty_label: "Pick a #{label}",
        options: WafRuleForm.picks(field, values).map { |value, text| {value: value, label: text} },
        trigger_class: tokens(input_classes, "h-10 vmd:h-9 text-[13px]")
      )
    end
  end

  def remove_button
    button(
      type: "button", "aria-label": "Remove condition", data: {action: "waf-rule#remove"},
      class: "vmd:row-start-1 vmd:col-start-5 inline-flex items-center justify-center h-9 border border-voodu-border text-voodu-muted hover:text-voodu-red cursor-pointer"
    ) { render Icon::TrashOutline.new(class: "w-3.5 h-3.5") }
  end

  # What `waf-rule` needs when somebody changes the field of a condition.
  def field_data
    hints = WafCondition::FORM_FIELDS.index_with { |field| WafCondition::FIELDS.fetch(field).to_h.slice(:hint, :pattern) }

    span(hidden: true, data: {waf_rule_target: "hints", hints: hints.to_json})

    WafRuleForm::PICKED.each_key do |field|
      template(data: {waf_rule_target: "picker", field: field}) { picker(field, "INDEX") }
    end
  end

  # ── The rest ──

  def where
    div(class: "flex flex-col gap-1.5") do
      div(class: tokens("grid grid-cols-1 gap-3", ("vmd:grid-cols-2" if @form.asks_servers?))) do
        choice("Servers", "servers[]", @form.server_choices, @rule.server_ids, "All servers") if @form.asks_servers?
        choice("Hosts", "hosts[]", @form.host_choices, @rule.hosts, "All hosts")
      end

      span(class: "text-[11.5px] leading-relaxed text-voodu-muted") { "A host that is not on the list goes in a Host condition." }
    end
  end

  def choice(label, name, options, selected, empty)
    div(class: "flex flex-col gap-1.5 min-w-0") do
      span(class: LABEL) { label }

      render Components::UI::Multiselect.new(
        name: name, options: options, selected: selected, empty_label: empty, group_label: label, filterable: true, list_names: true,
        trigger_class: tokens(input_classes, "h-10 vmd:h-9 text-[13px]")
      )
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

  # A rule that can hurt has two ways to save, and any other has one. Whichever
  # is there, the main one is green.
  def buttons
    harmless = !(@rule.action || "block").in?(WafRule::TRIABLE)

    render Components::Waf::SaveBar.new do
      submit("trial", "Save and record only", :primary, target: "trial", hidden: harmless)
      submit("now", "Save and block now", :secondary, target: "now", hidden: harmless)
      submit("now", "Save", :primary, target: "plain", hidden: !harmless)
    end
  end

  def submit(value, text, variant, target:, hidden:)
    render(
      Components::UI::Button.new(
        type: :submit, name: "save", value: value, variant: variant, size: :md, class: "h-10 vmd:h-9",
        hidden: hidden, data: {waf_rule_target: target}
      )
    ) { text }
  end

  # Sends the same fields to the test, into its own frame.
  def test_button
    button(
      type: "submit", hidden: true, tabindex: -1, formaction: test_waf_rules_path, formnovalidate: true,
      data: {waf_rule_target: "test", turbo_frame: WafRulesController::TEST_FRAME}
    ) { "Test" }
  end
end
