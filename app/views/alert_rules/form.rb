# frozen_string_literal: true

# Views::AlertRules::Form — the New/Edit alert rule PAGE (same shell as
# Views::Servers::Edit: page head, one SectionCard, actions inside the
# form). It was a modal once; a modal cannot host the org-wide target
# menu and the destinations picker without clipping, and every other
# New/Edit surface in the product is a page.
#
# The target is ONE select — "Host (entire server)" plus the
# workloads from the state-sync snapshot grouped by scope — encoded
# as `host` / `pod|<scope>|<name>`. Host-vs-pod is a single
# mutually-exclusive choice to the operator; splitting it into two
# controls would just invent an invalid in-between state.
#
# The alert-rule-form Stimulus controller keeps metric ↔ target
# combinations honest as the operator types (disk = host-only,
# req/s = deployments-only, a plugin metric = the Host row of a server with
# that plugin) and swaps the unit suffix. Metrics are listed in groups —
# General, then one per plugin with alertable metrics (AlertRule::METRIC_GROUPS). Server-side
# model validations remain the real guard.
class Views::AlertRules::Form < Views::Base
  def initialize(current_path:, rule:, targets: [], sites: {}, servers: [], destinations: [], current_server: nil, return_to: nil)
    @current_path = current_path
    @current_server = current_server
    @rule = rule
    @targets = targets
    @sites = sites
    # servers — the org's servers (M3): feeds BOTH the layout sidebar list and
    # the Target select (a Host per server + that server's pods). A rule targets
    # exactly one (server, host|pod). (Pre-rename this was two params — servers
    # for the layout + servers for the picker — but they carry the same data.)
    @servers = servers
    @destinations = destinations
    # return_to — the path cancel/close/save go back to (a full route, already
    # validated by the controller). Carried through the form as a hidden field so
    # the POST preserves it. Defaults to /alerts when the caller had no origin.
    @return_to = return_to || alerts_path
  end

  def view_template
    render Components::Layouts::Dashboard.new(
      current_path: @current_path, servers: @servers, current_server: @current_server,
      breadcrumb: overview_crumbs({label: "Alerts", href: alerts_path(tab: "rules")}, {label: title})
    ) do
      div(class: "px-3.5 vmd:px-6 py-4 vmd:py-5 flex flex-col gap-4 vmd:gap-5") do
        page_head
        div(class: "max-w-3xl") { form_card }
      end
    end
  end

  private

  def persisted?
    @rule.persisted?
  end

  def title
    persisted? ? "Edit alert rule" : "New alert rule"
  end

  # page_head, not `header` — that is a Phlex HTML tag method.
  def page_head
    div(class: "flex flex-col gap-1") do
      h1(class: "text-[17px] font-semibold text-voodu-text") { title }
      p(class: "text-[12.5px] text-voodu-muted") { "Fires when the metric holds past the threshold for the whole window" }
    end
  end

  def form_card
    render Components::UI::SectionCard.new(title: @rule.name.presence || "Rule") { form_body }
  end

  def form_body
    form(
      action: persisted? ? alert_rule_path(@rule) : alert_rules_path,
      method: "post",
      data: {
        turbo: false, controller: "alert-rule-form",
        # The JS knows no metric or plugin by name: it gets the maps from the
        # model, so a new plugin group needs no JS change.
        alert_rule_form_plugins_value: AlertRule::PLUGIN_FOR.to_json,
        alert_rule_form_units_value: AlertRule::UNITS.to_json,
        alert_rule_form_traffic_value: AlertRule::TRAFFIC_KINDS.to_json,
        alert_rule_form_fixed_value: AlertRule::FIXED_CONDITION_KINDS.to_json
      },
      id: "alert-rule-form",
      class: "flex flex-col"
    ) do
      div(class: "flex flex-col gap-4 p-3.5") { form_fields }
      form_actions
    end
  end

  def form_fields
    input(type: "hidden", name: "authenticity_token", value: form_authenticity_token)
    input(type: "hidden", name: "_method", value: "patch") if persisted?
    input(type: "hidden", name: "return_to", value: @return_to)

    field(label: "Name", error: @rule.errors[:name].first) do
      text_input(name: "alert_rule[name]", value: @rule.name, placeholder: "Host CPU ≥ 90%")
    end

    div(class: "grid grid-cols-1 vmd:grid-cols-2 gap-3") do
      field(label: "Metric", error: @rule.errors[:metric_kind].first) do
        metric_select
      end

      field(label: "Target", error: target_error) do
        target_select
      end
    end

    div(class: "grid grid-cols-1 vmd:grid-cols-2 gap-3") do
      field(
        label: "Condition",
        hint: "Direction + threshold the metric is compared against.",
        error: @rule.errors[:threshold].first
      ) do
        condition_inputs
      end

      field(
        label: "Sustained for",
        hint: "Every sample in this window must breach before it fires. A traffic metric counts the whole window. Whole minutes, 1 to 1440.",
        error: @rule.errors[:duration_minutes].first || @rule.errors[:duration_seconds].first
      ) do
        duration_input
      end
    end

    destinations_field
  end

  # Which destinations this rule notifies. Empty selection = DON'T SEND (the
  # honest default — the rule fires but notifies nowhere); "Select all" opts
  # into every destination. A DS multi-select dropdown backed by real checkboxes
  # (same submit shape as a plain checkbox group). When no destinations exist
  # yet, point the operator at the Destinations tab instead of an empty box.
  def destinations_field
    field(label: "Notify destinations", hint: "Leave empty to send nowhere; “Select all” notifies every destination.") do
      if @destinations.empty?
        div(class: "text-[12px] text-voodu-muted") do
          plain "No destinations configured. "
          a(href: alerts_path(tab: "destinations"), class: "text-voodu-link hover:underline") { "Add one" }
          plain " to send alerts to Slack, Telegram or a webhook."
        end
      else
        destinations_list
      end
    end
  end

  # The DS multiselect, from the design system rather than from here: this
  # markup used to live in this file, and the second caller would have copied
  # it — which is how two pickers in one product start behaving differently.
  #
  # `clear_sentinel` because this form UPDATES a record: a checkbox group with
  # nothing checked omits the key entirely, which would leave the association
  # unchanged instead of clearing it.
  def destinations_list
    render Components::UI::Multiselect.new(
      name: "alert_rule[alert_destination_ids][]",
      options: @destinations.map { |dest| {value: dest.id, label: dest.name, hint: dest.kind} },
      selected: @rule.alert_destination_ids & @destinations.map(&:id),
      empty_label: "Don't send",
      all_label: "All destinations",
      group_label: "Destinations",
      clear_sentinel: true,
      trigger_class: tokens(input_classes, "text-[13px]")
    )
  end

  def metric_select
    render Components::UI::Select.new(
      name: "alert_rule[metric_kind]", selected: @rule.metric_kind, groups: metric_groups,
      # Metric drives the target constraint + unit — its pick dispatches change,
      # which alert-rule-form listens for on the hidden input.
      input_data: {alert_rule_form_target: "metric", action: "change->alert-rule-form#metricChanged"}
    )
  end

  # metric_groups — General, then one group per plugin with alertable
  # metrics that a server of this org has installed. A group whose plugin no
  # server has stays out (nothing could be picked as its target), unless the
  # rule being edited already uses one of its metrics.
  def metric_groups
    AlertRule::METRIC_GROUPS.filter_map do |group|
      next unless group_available?(group)

      options = group[:metrics].map do |m|
        title = (group[:label] != "General") ? "#{group[:label]} · #{m[:label]}" : m[:label]

        [m[:kind], m[:label], title]
      end

      [group[:label], options]
    end
  end

  def group_available?(group)
    return true if group[:plugin].nil?
    return true if group[:metrics].any? { |m| m[:kind] == @rule.metric_kind }

    servers_for_select.any? { |server| server.plugin_installed?(group[:plugin]) }
  end

  # target_select — the DS custom dropdown (trigger + hidden input + filterable
  # menu), NOT a native <select>. One flat, server-prefixed list of targets
  # across the org (M3): a Host per server + that server's pods. The hidden
  # input carries the encoded value (`host|<server_id>` / `pod|<id>|<scope>|
  # <name>`); alert_rule_form#pickTarget syncs it + the trigger label + the
  # metric↔kind constraint. Org-wide pod lists get an in-menu search box.
  def target_select
    rows = target_rows

    div(class: "relative", data: {controller: "dropdown"}) do
      input(type: "hidden", name: "alert_rule[target]", value: current_target_value,
        data: {alert_rule_form_target: "target"})

      button(
        type: "button", data: {action: "click->dropdown#toggle"},
        class: tokens(input_classes, "flex items-center gap-2 text-[13px] cursor-pointer")
      ) do
        span(data: {alert_rule_form_target: "targetLabel"}, class: "flex-1 min-w-0 truncate text-left") { current_target_label(rows) }
        render Icon::ChevronDownOutline.new(class: "w-3.5 h-3.5 shrink-0 text-voodu-muted")
      end

      div(hidden: true, data: {dropdown_target: "menu"}, class: target_menu_classes) do
        dropdown_filter("Filter servers + pods…") if rows.size > 6
        rows.each { |row| target_option(row) }
        dropdown_empty
      end
    end
  end

  # target_rows — flat [{value, kind, label}] across the org: a Host per server
  # + its pods, each label server-prefixed when the org has >1 server (matches
  # the metrics builder). A gone-but-saved target (edited rule) is appended.
  def target_rows
    @target_rows ||= begin
      rows = servers_for_select.flat_map do |server|
        host = {value: "host|#{server.id}", kind: "host", label: target_label_for(server, "Host (entire server)"),
                plugins: plugins_on(server)}
        pods = targets_for(server).map do |t|
          {value: encode_target(t[:server_id], t[:scope], t[:name]), kind: t[:kind],
           label: target_label_for(server, "#{t[:scope]}/#{t[:name]}")}
        end
        sites = @sites.fetch(server.id, []).map do |site|
          {value: "site|#{server.id}|#{site}", kind: "site", label: target_label_for(server, "#{site} (site)")}
        end
        [host, *pods, *sites]
      end
      orphan = orphaned_target_row
      orphan ? rows + [orphan] : rows
    end
  end

  def multi_server?
    servers_for_select.size > 1
  end

  def target_label_for(server, base)
    multi_server? ? "#{server.name} · #{base}" : base
  end

  # target_option — a menu row. data-value/kind feed pickTarget + the metric↔kind
  # constraint; data-dropdown-target="option" makes it filterable; data-active
  # rings the current pick, data-disabled dims an incompatible kind.
  def target_option(row)
    active = row[:value] == current_target_value

    button(
      type: "button",
      data: {
        action: "click->alert-rule-form#pickTarget click->dropdown#close",
        dropdown_target: "option", alert_rule_form_target: "option",
        value: row[:value], kind: row[:kind], label: row[:label], active: active.to_s,
        plugins: row[:plugins].to_s
      },
      class: "flex items-center gap-2 w-full px-3 py-2 min-h-[34px] text-left text-[12.5px] text-voodu-text " \
             "hover:bg-voodu-hover data-[active=true]:text-voodu-accent-2 " \
             "data-[disabled=true]:opacity-40 data-[disabled=true]:pointer-events-none"
    ) do
      span(class: "w-3.5 shrink-0 text-voodu-accent-2", data: {alert_rule_form_target: "optionCheck"}) { active ? "✓" : "" }
      span(class: "flex-1 min-w-0 truncate", title: row[:label]) { row[:label] }
    end
  end

  # plugins_on — the alert-relevant plugins installed on a server, space-
  # separated, for the form's metric ↔ target constraint.
  def plugins_on(server)
    AlertRule::PLUGIN_FOR.values.uniq.select { |plugin| server.plugin_installed?(plugin) }.join(" ")
  end

  # servers_for_select — the org's servers; falls back to the current server so
  # the menu is never empty (a lone-server org / pre-servers state).
  def servers_for_select
    @servers.presence || [@current_server].compact
  end

  # targets_for — a server's pod targets (workloads), sorted by scope+name.
  def targets_for(server)
    @targets.select { |t| t[:server_id] == server.id }.sort_by { |t| [t[:scope], t[:name]] }
  end

  # An edited rule may point at a workload that has since left the snapshot
  # (scaled away, renamed). Keep it selectable — silently retargeting the rule on
  # edit would be worse than showing the truth — but label it as gone.
  def orphaned_target_row
    return if @rule.host_target?
    return orphaned_site_row if @rule.site
    return if current_target_value.blank?
    return if @targets.any? { |t| encode_target(t[:server_id], t[:scope], t[:name]) == current_target_value }

    {value: current_target_value, kind: "deployment", label: "#{@rule.target_scope}/#{@rule.target_name} (not running)"}
  end

  def orphaned_site_row
    return if @sites.fetch(@rule.server_id, []).include?(@rule.site)

    {value: current_target_value, kind: "site", label: "#{@rule.site} (no traffic)"}
  end

  def current_target_label(rows)
    rows.find { |r| r[:value] == current_target_value }&.dig(:label) || "Select a target"
  end

  # The menu is exactly as wide as the select above it. It used to size to
  # its content (`w-max`), and a long pod name such as
  # `apps · contagorda/sweep-idempotency-keys` pushed it past the card's
  # edge, which then scrolled sideways. Rows truncate instead and carry the
  # full label in `title`.
  def target_menu_classes
    "absolute left-0 right-0 top-[calc(100%+4px)] z-30 max-h-[300px] overflow-y-auto overflow-x-hidden scrollbar-hidden border border-voodu-border-2 bg-voodu-surface shadow-2xl"
  end

  # dropdown_filter + dropdown_empty live in Views::Base (shared with the
  # metrics builder's pickers).

  def encode_target(server_id, scope, name)
    "pod|#{server_id}|#{scope}|#{name}"
  end

  def current_target_value
    return "host|#{@rule.server_id}" if @rule.host_target?
    return "site|#{@rule.server_id}|#{@rule.site}" if @rule.site
    return nil if @rule.target_scope.blank?

    encode_target(@rule.server_id, @rule.target_scope, @rule.target_name)
  end

  def target_error
    @rule.errors[:target_kind].first ||
      @rule.errors[:target_scope].first ||
      @rule.errors[:target_name].first
  end

  # fs_down has no threshold to tune ("down" is the condition), so its pick
  # swaps the inputs for a sentence; the model pins the condition anyway.
  def condition_inputs
    p(
      hidden: !AlertRule::FIXED_CONDITION_KINDS.include?(@rule.metric_kind),
      data: {alert_rule_form_target: "downNote"},
      class: "flex items-center h-9 text-[12.5px] text-voodu-text-2"
    ) { "Fires when FreeSWITCH does not answer for the whole window." }

    div(class: "flex items-stretch gap-2", hidden: AlertRule::FIXED_CONDITION_KINDS.include?(@rule.metric_kind),
      data: {alert_rule_form_target: "condition"}) do
      div(class: "w-20 shrink-0") do
        ds_select(
          name: "alert_rule[comparator]",
          selected: (@rule.comparator == "lte") ? "lte" : "gte",
          options: [["gte", "≥"], ["lte", "≤"]]
        )
      end

      div(class: "relative flex-1") do
        input(
          type: "number", name: "alert_rule[threshold]", value: threshold_value,
          step: "0.1", min: "0.1", inputmode: "decimal",
          data: {alert_rule_form_target: "threshold"},
          class: tokens(input_classes, "pr-14 font-voodu-mono text-[12.5px]")
        )
        span(
          class: "absolute right-3 top-1/2 -translate-y-1/2 text-[11px] text-voodu-muted pointer-events-none",
          data: {alert_rule_form_target: "unit"}
        ) { @rule.unit }
      end
    end
  end

  def threshold_value
    return nil if @rule.threshold.nil?

    (@rule.threshold % 1 == 0) ? @rule.threshold.to_i : @rule.threshold
  end

  # A free number in minutes, not a fixed list: the old six presets could
  # not express "3 minutes" or "45 minutes", and there is no principled reason
  # an operator's window must be one of ours. Bounds are enforced by the model
  # (MIN/MAX_DURATION_MINUTES) and mirrored here so the browser refuses early.
  def duration_input
    div(class: "relative") do
      input(
        type: "number", name: "alert_rule[duration_minutes]", value: @rule.duration_minutes,
        step: "1", min: AlertRule::MIN_DURATION_MINUTES, max: AlertRule::MAX_DURATION_MINUTES,
        inputmode: "numeric", placeholder: "5",
        class: tokens(input_classes, "pr-14 font-voodu-mono text-[12.5px]")
      )
      span(class: "absolute right-3 top-1/2 -translate-y-1/2 text-[11px] text-voodu-muted pointer-events-none") { "min" }
    end
  end

  # ds_select — delegates to the extracted Components::UI::Select. The markup
  # and the two Stimulus controllers moved there when the members screen needed
  # the same picker; this stays so the call sites in this form read unchanged.
  def ds_select(name:, selected:, options:, input_data: {})
    render Components::UI::Select.new(
      name: name, selected: selected, options: options, input_data: input_data
    )
  end

  # field + input_classes live in Views::Base (shared by every New/Edit form).

  def text_input(name:, value: nil, placeholder: nil)
    input(
      type: "text", name: name, value: value, placeholder: placeholder,
      autocomplete: "off",
      class: tokens(input_classes, "text-[13px]")
    )
  end

  # Inside the form, so Enter submits without a hidden submit input and the
  # button needs no `form:` attribute (the modal footer lived outside it).
  def form_actions
    div(class: "flex flex-col vmd:flex-row vmd:items-center gap-2 p-3.5 border-t border-voodu-border") do
      button(
        type: "submit",
        class: "inline-flex items-center justify-center gap-1.5 px-3 h-9 border border-voodu-accent-line bg-voodu-btn-accent text-voodu-on-accent text-[12.5px] font-medium hover:bg-voodu-btn-accent-hover"
      ) do
        render Icon::CheckOutline.new(class: "w-3.5 h-3.5")
        span { persisted? ? "Save changes" : "Create rule" }
      end

      a(
        href: @return_to,
        class: "inline-flex items-center justify-center px-3 h-9 border border-voodu-border bg-voodu-surface text-voodu-text-2 text-[12.5px] font-medium hover:bg-voodu-surface-2 hover:text-voodu-text"
      ) { "Cancel" }

      span(class: "text-[11.5px] text-voodu-muted vmd:ml-auto") do
        plain "Evaluated every 30s against the local warehouse."
      end
    end
  end
end
