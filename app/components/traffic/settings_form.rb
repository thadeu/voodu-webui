# frozen_string_literal: true

# Components::Traffic::SettingsForm — the options, in the order somebody
# thinks about them. What each value means, and what "Mixed" does, is in
# TrafficSettingsForm.
class Components::Traffic::SettingsForm < Components::Base
  def initialize(form:)
    @form = form
  end

  def view_template
    form(
      method: "post", action: traffic_settings_path, autocomplete: "off", class: "group/settings flex flex-col gap-4",
      data: Components::UI::UnsavedChanges.form_data(changed: @form.errors.any?)
    ) do
      input(type: "hidden", name: "_method", value: "patch")
      input(type: "hidden", name: "authenticity_token", value: form_authenticity_token)
      input(type: "hidden", name: "server", value: @form.server_key) if @form.server_key

      errors if @form.errors.any?
      privacy
      what_to_count
      storage
      proxy
      alerts
      country_database
      save_bar

      render Components::UI::UnsavedChanges.new
    end
  end

  private

  def errors
    render Components::UI::Callout.new(tone: :danger, title: "Nothing was saved") do
      ul(class: "m-0 pl-4 text-[12.5px] text-voodu-text-2") { @form.errors.each_value { |message| li { message } } }
    end
  end

  def privacy
    group("Privacy", "An IP address is personal data. Voodu deletes it from your server and from this panel after the period below.") do
      choice("ip_mode", "A shortened IP (203.0.113.0) still shows the country, but cannot feed an IP block.")
      choice("ip_hours", "The rest of the request stays, with no IP.")
      toggle("group_paths", "/users/8841 becomes /users/:id. Query strings are never stored, because they can carry tokens.")
    end
  end

  def what_to_count
    group("What to count") do
      toggle("enabled", "Turn off to stop recording requests. The sites keep working.")
      toggle("ignore_assets", "Images, CSS, JavaScript and fonts.")
      toggle("ignore_health_checks", "Requests to /up, /health and /healthz.")
      toggle("ignore_console", "The pages of Voodu that you and your team open while signed in. Its public pages, such as the sign-in, still count.")
      addresses("ignore_ips", "Your office, your uptime monitor. One address or range per line. They are not counted.", "192.0.2.40\n198.51.100.0/28")
    end
  end

  def storage
    group("Storage", "For each server. The same limits apply to the server and to this panel.") do
      choice("request_days", "All filters work inside this period.")
      choice("hourly_days", "Only host, country and response can be filtered.")
      choice("disk_limit_mb", "At the limit, the oldest requests go first.")
      disk_use if disks.any?
    end
  end

  def proxy
    group("Proxy and HTTPS") do
      toggle("trust_cloudflare", "Reads the visitor's IP that Cloudflare sends, only when the request comes from Cloudflare.")
      addresses("trusted_proxies", "Only add a proxy that you control. It can declare any visitor IP.", "10.0.0.0/24")
      toggle(
        "https_redirect",
        "Answers 308 to every http:// address of a site with TLS. Visitors who already came by HTTPS through " \
        "Cloudflare are never redirected, so its Flexible mode does not loop."
      )
    end
  end

  def alerts
    group("Alerts", "Sent to the destinations of your Alerts page, where you can also change the numbers.") do
      toggle("alert_5xx", "For each host with at least 20 requests in the period.")
      toggle("alert_spike", "Compared with the same hour of the last 7 days. It needs 3 days of history.")
      toggle("alert_waf", "Shows the top rule and the top country.")
      no_destinations if Current.org && Current.org.alert_destinations.enabled.none?
    end
  end

  def no_destinations
    p(class: "m-0 px-3.5 py-3 text-[12.5px] text-voodu-amber") do
      plain "There is no destination yet, so an alert only shows on the Alerts page. "
      a(href: alerts_path(tab: "destinations"), class: "text-voodu-link no-underline hover:underline") { "Add one" }
    end
  end

  def country_database
    group("Country database") do
      row("DB-IP Lite", "A new version comes out each month and is installed by itself.") do
        div(class: "flex flex-col gap-0.5 text-[12.5px] text-voodu-text-2 vmd:text-right") do
          @form.servers.each { |server| span { "#{server.name}: #{country_version(server)}" } }
        end
      end
    end
  end

  def country_version(server) = @form.settings.fetch(server.id).report["country_db"].presence || "not installed yet"

  # ── Rows ──

  def group(title, note = nil, &rows)
    render Components::UI::SectionCard.new(title: title) do
      p(class: "m-0 px-3.5 pt-3 text-[12.5px] leading-relaxed text-voodu-muted") { note } if note
      div(class: "divide-y divide-voodu-border", &rows)
    end
  end

  def row(title, description, error: nil)
    div(class: "flex flex-col vmd:flex-row vmd:items-center gap-2.5 vmd:gap-6 px-3.5 py-3") do
      div(class: "flex-1 min-w-0") { row_text(title, description, error) }
      div(class: "vmd:w-[260px] vmd:shrink-0 vmd:flex vmd:justify-end [&>*]:w-full") { yield }
    end
  end

  def row_text(title, description, error)
    div(class: "text-[13px] font-medium text-voodu-text") { title }
    div(class: "mt-0.5 text-[12px] leading-relaxed text-voodu-muted") { description }
    div(class: "mt-1 text-[12px] text-voodu-red") { error } if error
  end

  def field_row(name, description, &control)
    input(type: "hidden", name: "was[#{name}]", value: @form.original(name))
    row(TrafficSettingsForm::LABELS.fetch(name), description, error: @form.errors[name], &control)
  end

  def choice(name, description)
    field_row(name, description) do
      render Components::UI::Select.new(name: "settings[#{name}]", options: @form.options(name), selected: @form.text(name))
    end
  end

  # A switch has two positions. With servers that differ it would have to lie
  # about one of them, so there it is a list with "Mixed" on top.
  def toggle(name, description)
    return field_row(name, description) { mixed_toggle(name) } if @form.mixed?(name)

    input(type: "hidden", name: "was[#{name}]", value: @form.original(name))

    label(class: "flex items-center gap-4 px-3.5 py-3 cursor-pointer") do
      span(class: "flex-1 min-w-0 block") { row_text(TrafficSettingsForm::LABELS.fetch(name), description, @form.errors[name]) }
      input(type: "hidden", name: "settings[#{name}]", value: "0")
      render Components::UI::Switch.new(name: "settings[#{name}]", value: "1", checked: @form.text(name) == "1")
    end
  end

  def mixed_toggle(name)
    render Components::UI::Select.new(
      name: "settings[#{name}]", selected: @form.text(name), options: [["", "Mixed"], ["1", "On"], ["0", "Off"]]
    )
  end

  def addresses(name, description, example)
    field_row(name, description) do
      textarea(
        name: "settings[#{name}]", rows: 3, spellcheck: "false", autocomplete: "off",
        "aria-label": TrafficSettingsForm::LABELS.fetch(name),
        placeholder: @form.mixed?(name) ? "Mixed. What you write here replaces the list of each server." : example,
        class: tokens(input_classes, "h-auto py-2 resize-y font-voodu-mono text-[12px]")
      ) { @form.text(name) }
    end
  end

  # ── Disk ──

  def disks
    @disks ||= @form.servers.filter_map { |server|
      setting = @form.settings.fetch(server.id)
      used = setting.report["disk_bytes"]

      [server.name, used, setting.options["disk_limit_mb"].to_i.megabytes] if used
    }
  end

  def disk_use
    div(class: "px-3.5 py-3 flex flex-col gap-2.5") do
      disks.each { |name, used, limit| disk_bar(name, used, limit) }
    end
  end

  def disk_bar(name, used, limit)
    size = ->(bytes) { ActiveSupport::NumberHelper.number_to_human_size(bytes) }

    div do
      div(class: "flex justify-between gap-3 text-[12px] text-voodu-text-2 tabular-nums") do
        span(class: "truncate") { name }
        span { "#{size.call(used)} of #{size.call(limit)}" }
      end
      div(class: "mt-1.5 h-1.5 bg-voodu-surface-3", "aria-hidden": "true") do
        div(class: "h-full bg-voodu-accent", style: "width: #{(used * 100.0 / limit).clamp(0, 100).round(1)}%")
      end
    end
  end

  def save_bar
    div(class: "sticky bottom-0 z-10 flex items-center justify-end gap-3 py-3 bg-voodu-bg border-t border-voodu-border") do
      span(class: "hidden vmd:inline text-[12px] text-voodu-muted group-data-[dirty=true]/settings:hidden") { "Only what you change is sent." }
      span(class: "hidden text-[12px] text-voodu-amber group-data-[dirty=true]/settings:inline") { "Unsaved changes" }

      render(Components::UI::Button.new(type: :submit, size: :md, class: "w-full vmd:w-auto min-h-10")) { "Save" }
    end
  end
end
