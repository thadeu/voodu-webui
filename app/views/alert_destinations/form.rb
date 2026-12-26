# frozen_string_literal: true

# Views::AlertDestinations::Form — New/Edit destination PAGE (same shell
# as Views::AlertRules::Form / Views::Servers::Edit). It was a modal; the
# body editor wants height and the help popover had to portal out of the
# dialog to stay visible — on a page both just fit. One
# generic kind (webhook): a URL + optional auth header + optional JSON
# body template with {{tokens}}. The body-template popover ships
# starter templates for Slack / Telegram / PagerDuty / Zapier so any
# provider is a copy-and-tweak away — no hardcoded provider config.
#
# The URL is encrypted at rest; on edit it's pre-filled (masked) with
# an eye toggle so the operator can verify it. The auth header value
# stays blank-keeps (more sensitive; not pre-filled).
class Views::AlertDestinations::Form < Views::Base
  # Token list shown under the body field.
  # Body-template reference shown in the help popover (the ? next to
  # the field), so the form itself stays uncluttered.
  TOKEN_DOCS = [
    ["{{rule}}", "rule name"],
    ["{{state}}", "firing / resolved"],
    ["{{target}}", "host or pod label"],
    ["{{metric}}", "cpu / memory / disk / req_s"],
    ["{{value}}", "current value (rounded)"],
    ["{{threshold}}", "configured threshold"],
    ["{{peak}}", "peak value in the window"],
    ["{{unit}}", %(% or "req/s")],
    ["{{server}}", "server name"],
    ["{{details}}", "traffic alerts: main path, rule, country"],
    ["{{started_at}}", "fired at (your timezone)"],
    ["{{resolved_at}}", "resolved at (blank while firing)"],
    ["{{url}}", "link to /alerts (needs APP_BASE_URL)"],
    ["{{event_action}}", "PagerDuty: trigger / resolve"],
    ["{{dedup_key}}", "stable de-dup hash (PagerDuty)"]
  ].freeze

  FILTER_DOCS = [
    ["slice: start, len", "{{dedup_key | slice: 0, 6}} → first 6 chars"],
    ["truncate: n", "{{rule | truncate: 40}} → clip + …"],
    ["upcase / downcase", "{{metric | upcase}}"],
    ["capitalize", "{{state | capitalize}} → Firing"],
    ["strip", "trim surrounding whitespace"],
    ["replace: a, b", %({{target | replace: "/", "-"}})],
    ["append / prepend", %({{value | append: "%"}})],
    ["default: x", %({{resolved_at | default: "—"}})]
  ].freeze

  EXAMPLES = [
    '"text": "🚨 {{rule}} — {{state}}"',
    '"dedup_key": "{{dedup_key | slice: 0, 8}}"',
    '"summary": "{{rule | truncate: 60}}"'
  ].freeze

  def initialize(current_path:, destination:, servers: [], current_server: nil, return_to: nil)
    @current_path = current_path
    @servers = servers
    @current_server = current_server
    @destination = destination
    # return_to — where Cancel and the post-save redirect land (validated by
    # the controller). Defaults to the Destinations tab the operator came from.
    @return_to = return_to || alerts_path(tab: "destinations")
  end

  def view_template
    render Components::Layouts::Dashboard.new(
      current_path: @current_path, servers: @servers, current_server: @current_server,
      breadcrumb: overview_crumbs({label: "Alerts", href: alerts_path(tab: "destinations")}, {label: title})
    ) do
      div(class: "px-3.5 vmd:px-6 py-4 vmd:py-5 flex flex-col gap-4 vmd:gap-5") do
        page_head
        div(class: "max-w-5xl") { form_card }
      end
    end
  end

  private

  def persisted?
    @destination.persisted?
  end

  def title
    persisted? ? "Edit destination" : "New destination"
  end

  # page_head, not `header` — that is a Phlex HTML tag method.
  def page_head
    div(class: "flex flex-col gap-1") do
      h1(class: "text-[17px] font-semibold text-voodu-text") { title }
      p(class: "text-[12.5px] text-voodu-muted") { @destination.email? ? "Email people of this org when an alert fires or resolves" : "POST a request to this target when an alert fires or resolves" }
    end
  end

  def form_card
    render Components::UI::SectionCard.new(title: @destination.name.presence || "Destination") { form_body }
  end

  # Two columns at vmd+: the connection + delivery settings on the left,
  # and the tall body editor alone on the right where it gets the height.
  # The single webhook kind is implicit (hidden field) — no Type picker.
  def form_body
    form(
      action: persisted? ? alert_destination_path(@destination) : alert_destinations_path,
      method: "post",
      data: {turbo: false},
      id: "destination-form",
      class: "flex flex-col"
    ) do
      div(class: "p-3.5") do
        input(type: "hidden", name: "authenticity_token", value: form_authenticity_token)
        input(type: "hidden", name: "_method", value: "patch") if persisted?
        input(type: "hidden", name: "alert_destination[kind]", value: @destination.kind)
        input(type: "hidden", name: "return_to", value: @return_to)

        kind_picker

        if @destination.email?
          email_fields
        else
          webhook_fields
        end
      end

      form_actions
    end
  end

  # Webhook or Email, for a new destination where this installation sends
  # mail (our cloud). Links, not a client-side toggle: each kind is its own
  # form, so nothing hidden is ever submitted.
  def kind_picker
    return if persisted? || !Mailing.enabled?

    div(class: "flex items-center gap-1.5 mb-4", role: "tablist") do
      [["webhook", "Webhook"], ["email", "Email"]].each do |kind, label|
        current = @destination.kind == kind

        a(
          href: new_alert_destination_path(kind: kind, return_to: @return_to),
          role: "tab",
          "aria-selected": current.to_s,
          class: tokens(
            "inline-flex items-center px-3 h-8 border text-[12.5px] font-medium",
            current ? "border-voodu-accent-line bg-voodu-accent-dim text-voodu-text" : "border-voodu-border bg-voodu-surface text-voodu-text-2 hover:bg-voodu-surface-2"
          )
        ) { label }
      end
    end
  end

  def email_fields
    div(class: "flex flex-col gap-4 vmd:max-w-[480px]") do
      field(label: "Name", error: @destination.errors[:name].first) do
        text_input(name: "alert_destination[name]", value: @destination.name, placeholder: "On-call team")
      end

      recipients_field
      triggers_field
    end
  end

  # The owner and the members of this org, picked from a dropdown. Invited
  # people are left out until they accept.
  def recipients_field
    field(label: "People", hint: "Owner and members of this org. Someone who leaves stops getting it.", error: @destination.errors[:recipient_ids].first) do
      input(type: "hidden", name: "alert_destination[recipient_ids][]", value: "")

      render Components::UI::Multiselect.new(
        name: "alert_destination[recipient_ids][]",
        options: member_options,
        selected: Array(@destination.recipient_ids).map(&:to_s),
        empty_label: "Pick people",
        group_label: "People"
      )
    end
  end

  def member_options
    @destination.org.memberships.active.includes(:user).order(:role, :created_at).map do |membership|
      user = membership.user

      {value: user.id.to_s, label: user.name.presence || user.email, hint: "#{user.email} · #{membership.role}"}
    end
  end

  def webhook_fields
    div(class: "flex flex-col vmd:flex-row gap-4 vmd:gap-5") do
      div(class: "flex flex-col gap-4 vmd:w-[320px] vmd:shrink-0") do
        field(label: "Name", error: @destination.errors[:name].first) do
          text_input(name: "alert_destination[name]", value: @destination.name, placeholder: "Slack #ops")
        end
        url_field
        auth_header_field
        triggers_field
      end

      div(class: "flex flex-col vmd:flex-1 min-w-0") do
        body_template_field
      end
    end
  end

  def url_field
    field(label: "Webhook URL", hint: url_hint, error: @destination.errors[:endpoint].first) do
      div(class: "relative", data: {controller: "reveal"}) do
        input(
          # New: visible while pasting. Edit: pre-filled + masked, eye reveals.
          type: persisted? ? "password" : "text",
          name: "alert_destination[endpoint]",
          value: persisted? ? @destination.endpoint : nil,
          placeholder: "https://hooks.slack.com/… · https://api.telegram.org/bot…/sendMessage",
          autocomplete: "off", spellcheck: "false",
          data: {reveal_target: "input"},
          class: tokens(input_classes, "pr-10 font-voodu-mono text-[12.5px]")
        )
        button(
          type: "button",
          title: "Show / hide URL",
          data: {action: "click->reveal#toggle"},
          class: "absolute right-[1px] top-[1px] bottom-[1px] px-2.5 text-voodu-muted hover:text-voodu-text border-l border-voodu-border bg-voodu-surface inline-flex items-center"
        ) { render Icon::EyeOutline.new(class: "w-3.5 h-3.5") }
      end
    end
  end

  def url_hint
    persisted? ? "Leave blank to keep the current URL." : "http(s) endpoint we POST to. The eye reveals it."
  end

  # Optional custom auth header — free-form name + value so any scheme
  # works (Authorization: Bearer …, x-api-key: …, etc.).
  def auth_header_field
    div(class: "flex flex-col gap-1.5") do
      span(class: "text-[11px] font-semibold uppercase tracking-[0.06em] text-voodu-text-2") { "Auth header (optional)" }

      div(class: "grid grid-cols-1 vmd:grid-cols-2 gap-2") do
        text_input(name: "alert_destination[secret_header]", value: @destination.secret_header,
          placeholder: "Authorization / x-api-key", mono: true)
        text_input(name: "alert_destination[secret]", value: nil,
          placeholder: persisted? ? "•••••• (unchanged)" : "Bearer … / your-key", mono: true)
      end

      hint_or_error(:secret, "Header name + value. Blank = no auth; value blank on edit keeps it.")
    end
  end

  # Optional JSON body template with {{tokens}}. A popover offers
  # starter templates per provider (fills the textarea).
  def body_template_field
    div(class: "flex flex-col gap-1.5 vmd:flex-1 vmd:min-h-0", data: {controller: "template-picker json-editor"}) do
      div(class: "flex items-center justify-between gap-2") do
        span(class: "text-[11px] font-semibold uppercase tracking-[0.06em] text-voodu-text-2") { "Body template (optional)" }
        div(class: "flex items-center gap-1.5") do
          help_popover
          format_button
          templates_popover
        end
      end

      code_editor

      if (err = @destination.errors[:body_template].first)
        error_line(err)
      else
        div(class: "text-[11.5px] text-voodu-muted") do
          plain "Valid JSON, sent as-is — blank uses the default payload. "
          plain "Tap "
          render Icon::QuestionMarkCircleOutline.new(class: "inline w-3 h-3 -mt-0.5")
          plain " for tokens & filters."
        end
      end
    end
  end

  # Real textarea + a syntax-highlighted layer painted behind it (the
  # json-editor controller keeps them in sync). The textarea keeps the
  # form field name, so submit/validation are unchanged.
  def code_editor
    div(
      class: "voodu-code relative overflow-hidden resize-y min-h-[220px] vmd:flex-1 " \
             "border border-voodu-border bg-voodu-surface " \
             "focus-within:border-voodu-accent focus-within:ring-1 focus-within:ring-voodu-accent-line"
    ) do
      pre(class: "voodu-code__hl", "aria-hidden": "true", data: {json_editor_target: "highlight"})
      div(class: "voodu-code__gutter", "aria-hidden": "true", data: {json_editor_target: "gutter"})

      textarea(
        name: "alert_destination[body_template]",
        spellcheck: "false", autocapitalize: "off", autocomplete: "off", autocorrect: "off",
        placeholder: %({\n  "text": "{{rule}} is {{state}} on {{target}} ({{value}}{{unit}})"\n}),
        class: "voodu-code__input",
        data: {template_picker_target: "textarea", json_editor_target: "input", action: "input->json-editor#render keydown->json-editor#keydown"}
      ) { @destination.body_template }
    end
  end

  def format_button
    button(
      type: "button",
      data: {action: "json-editor#format", tooltip: "Format JSON"},
      class: "inline-flex items-center gap-1 px-2 h-6 text-[11px] text-voodu-text-2 border border-voodu-border bg-voodu-surface hover:bg-voodu-surface-2 transition-colors"
    ) do
      render Icon::CodeBracketOutline.new(class: "w-3 h-3 shrink-0")
      span { "Format" }
    end
  end

  # Tokens + filters reference. A popover (not a drawer): a side drawer
  # would cover the very editor it documents; this is peek-and-dismiss,
  # in-flow with the Templates popover beside it.
  def help_popover
    div(class: "relative", data: {controller: "popover"}) do
      button(
        type: "button",
        "aria-label": "Body template tokens & filters",
        data: {action: "click->popover#toggle", popover_target: "trigger", tooltip: "Tokens & filters"},
        class: "inline-flex items-center justify-center w-6 h-6 text-voodu-muted hover:text-voodu-text hover:bg-voodu-surface-2 transition-colors"
      ) do
        render Icon::QuestionMarkCircleOutline.new(class: "w-4 h-4")
      end

      # The popover controller portals this menu to <body> (no dialog on a
      # page) and positions it. Position/max-height are set in JS; only the
      # look stays here.
      div(
        hidden: true,
        data: {popover_target: "menu"},
        class: "w-[400px] max-w-[calc(100vw-32px)] overflow-y-auto " \
               "border border-voodu-border-2 bg-voodu-surface shadow-2xl p-3.5 flex flex-col gap-3.5"
      ) do
        help_section("Tokens", TOKEN_DOCS)
        help_section("Filters (Liquid-style)", FILTER_DOCS)
        help_examples
      end
    end
  end

  def help_section(title, rows)
    div(class: "flex flex-col gap-1.5") do
      span(class: "text-[10px] font-semibold uppercase tracking-[0.07em] text-voodu-muted") { title }
      div(class: "flex flex-col gap-1") do
        rows.each do |code, desc|
          div(class: "flex items-baseline gap-2 text-[11.5px]") do
            span(class: "font-voodu-mono text-voodu-text-2 shrink-0") { code }
            span(class: "text-voodu-muted min-w-0") { desc }
          end
        end
      end
    end
  end

  def help_examples
    div(class: "flex flex-col gap-1.5") do
      span(class: "text-[10px] font-semibold uppercase tracking-[0.07em] text-voodu-muted") { "Examples" }
      div(class: "font-voodu-mono text-[11px] text-voodu-text-2 bg-voodu-surface-2 border border-voodu-border-2 p-2 flex flex-col gap-1") do
        EXAMPLES.each { |line| div(class: "break-all") { line } }
      end
    end
  end

  def templates_popover
    div(class: "relative", data: {controller: "dropdown"}) do
      button(
        type: "button",
        title: "Insert a starter template",
        data: {action: "click->dropdown#toggle"},
        class: "inline-flex items-center gap-1 px-2 h-6 text-[11px] text-voodu-text-2 border border-voodu-border bg-voodu-surface hover:bg-voodu-surface-2 transition-colors"
      ) do
        render Icon::DocumentDuplicateOutline.new(class: "w-3 h-3 shrink-0")
        span { "Templates" }
        render Icon::ChevronDownOutline.new(class: "w-2.5 h-2.5 opacity-70")
      end

      div(
        hidden: true,
        data: {dropdown_target: "menu"},
        class: "absolute right-0 top-[calc(100%+4px)] z-40 w-[200px] border border-voodu-border-2 bg-voodu-surface shadow-2xl divide-y divide-voodu-border-2"
      ) do
        PROVIDER_TEMPLATES.each do |label, json|
          button(
            type: "button",
            data: {template: json, action: "click->template-picker#fill click->dropdown#close"},
            class: "flex items-center gap-2 w-full px-3 py-2 text-left text-[12.5px] text-voodu-text-2 hover:bg-voodu-surface-2 hover:text-voodu-text"
          ) do
            render Icon::DocumentDuplicateOutline.new(class: "w-3 h-3 shrink-0 text-voodu-muted")
            span { label }
          end
        end
      end
    end
  end

  def triggers_field
    field(label: "Notify on", error: @destination.errors[:base].first) do
      div(class: "flex flex-col gap-2") do
        checkbox_row("alert_destination[on_firing]", "Firing", @destination.on_firing != false)
        checkbox_row("alert_destination[on_resolved]", "Resolved", @destination.on_resolved != false)
        enabled_row
      end
    end
  end

  def checkbox_row(name, label, checked)
    label(class: "inline-flex items-center gap-2 text-[12.5px] text-voodu-text-2 cursor-pointer select-none") do
      input(type: "hidden", name: name, value: "0")
      input(type: "checkbox", name: name, value: "1", checked: checked, class: "w-3.5 h-3.5 accent-voodu-accent")
      span { label }
    end
  end

  def enabled_row
    label(class: "inline-flex items-center gap-2 text-[12.5px] text-voodu-text-2 cursor-pointer select-none mt-1 pt-2 border-t border-voodu-border-2") do
      input(type: "hidden", name: "alert_destination[enabled]", value: "0")
      input(type: "checkbox", name: "alert_destination[enabled]", value: "1",
        checked: @destination.enabled != false, class: "w-3.5 h-3.5 accent-voodu-accent")
      span { "Enabled" }
    end
  end

  # ---- shared field plumbing (field + input_classes live in Views::Base) ----

  def hint_or_error(field, hint)
    err = @destination.errors[field].first
    err ? error_line(err) : div(class: "text-[11.5px] text-voodu-muted") { hint }
  end

  def error_line(message)
    div(class: "text-[11.5px] text-voodu-red inline-flex items-center gap-1.5") do
      span(class: "inline-block w-[5px] h-[5px] rounded-full bg-voodu-red", "aria-hidden": "true")
      span { message }
    end
  end

  def text_input(name:, value: nil, placeholder: nil, mono: false)
    input(
      type: "text", name: name, value: value, placeholder: placeholder,
      autocomplete: "off", spellcheck: "false",
      class: tokens(input_classes, mono ? "font-voodu-mono text-[12.5px]" : "text-[13px]")
    )
  end

  # Inside the form (the modal footer lived outside it, hence the old
  # `form:` attribute). Enter in any field submits.
  def form_actions
    div(class: "flex flex-col vmd:flex-row vmd:items-center gap-2 p-3.5 border-t border-voodu-border") do
      button(
        type: "submit",
        class: "inline-flex items-center justify-center gap-1.5 px-3 h-9 border border-voodu-accent-line bg-voodu-btn-accent text-voodu-on-accent text-[12.5px] font-medium hover:bg-voodu-btn-accent-hover"
      ) do
        render Icon::CheckOutline.new(class: "w-3.5 h-3.5")
        span { persisted? ? "Save changes" : "Create destination" }
      end

      a(
        href: @return_to,
        class: "inline-flex items-center justify-center px-3 h-9 border border-voodu-border bg-voodu-surface text-voodu-text-2 text-[12.5px] font-medium hover:bg-voodu-surface-2 hover:text-voodu-text"
      ) { "Cancel" }

      span(class: "text-[11.5px] text-voodu-muted vmd:ml-auto") { "Delivered asynchronously, with retries." }
    end
  end

  # Starter body templates per provider. The operator fills the URL
  # (and provider-specific bits like chat_id / routing_key) separately.
  PROVIDER_TEMPLATES = {
    "Slack" => <<~JSON.strip,
      {
        "text": "🚨 *{{rule}}* — {{state}}\\n`{{target}}` at {{value}}{{unit}} (threshold {{threshold}}{{unit}})"
      }
    JSON
    "Telegram" => <<~JSON.strip,
      {
        "chat_id": "YOUR_CHAT_ID",
        "parse_mode": "HTML",
        "disable_web_page_preview": true,
        "text": "🚨 <b>{{rule}}</b>\\n<i>{{state}}</i>\\n\\n📦 <code>{{target}}</code>\\n📊 {{metric}}: {{value}}{{unit}} (limite {{threshold}}{{unit}})\\n🕐 {{started_at}}"
      }
    JSON
    "PagerDuty" => <<~JSON.strip,
      {
        "routing_key": "YOUR_ROUTING_KEY",
        "event_action": "{{event_action}}",
        "dedup_key": "{{dedup_key}}",
        "payload": {
          "summary": "{{rule}} {{state}} — {{target}} at {{value}}{{unit}}",
          "severity": "critical",
          "source": "{{server}}",
          "custom_details": { "metric": "{{metric}}", "value": "{{value}}{{unit}}", "threshold": "{{threshold}}{{unit}}" }
        }
      }
    JSON
    "Zapier" => <<~JSON.strip
      {
        "event": "{{state}}",
        "rule": "{{rule}}",
        "target": "{{target}}",
        "metric": "{{metric}}",
        "value": "{{value}}",
        "unit": "{{unit}}",
        "threshold": "{{threshold}}",
        "server": "{{server}}",
        "started_at": "{{started_at}}"
      }
    JSON
  }.freeze
end
