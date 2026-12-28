# frozen_string_literal: true

# Traffic Configurations, the full page. The form is drawn once and never
# reloaded; only the state of each server polls, so nobody loses what they are
# typing.
class Views::Traffic::Settings < Views::Base
  def initialize(current_path:, form:, servers: [], current_server: nil)
    @current_path = current_path
    @servers = servers
    @current_server = current_server
    @form = form
  end

  def view_template
    render Components::Layouts::Dashboard.new(
      current_path: @current_path, servers: @servers, current_server: @current_server,
      breadcrumb: overview_crumbs({label: "Traffic", href: traffic_path}, {label: "Configurations"})
    ) do
      div(class: "px-3.5 vmd:px-6 py-4 vmd:py-5 flex flex-col gap-4") do
        heading
        render Components::Traffic::Tabs.new(current: :settings)
        sync_status
        render Components::Traffic::SettingsForm.new(form: @form)
        render Components::Traffic::DeleteData.new(form: @form)
      end
    end
  end

  private

  def heading
    page = Components::UI::PageHeader.new(title: "Traffic Configurations")
      .with_subtitle { p(class: "m-0 mt-1 text-[12.5px] text-voodu-muted") { "Applies to #{@form.servers.map(&:name).to_sentence}" } }

    page.with_actions { server_picker } if @form.all_servers.many?

    render page
  end

  def server_picker
    # "Keep editing" stays on the servers of the page, so the list goes back too.
    actions = "change->auto-submit#submit dirty-form:stay@window->auto-submit#reset"

    form(method: "get", action: traffic_settings_path, data: {controller: "auto-submit", action: actions}, class: "w-full vmd:w-[220px]") do
      render Components::UI::Select.new(
        name: "server", selected: @form.server_key.to_s, input_data: {label: "Server"},
        options: [["", "All servers"], *@form.all_servers.map { |server| [server.key, server.name] }]
      )
    end
  end

  # Drawn here at once, then every few seconds: a change usually lands in one.
  def sync_status
    div(data: {controller: "polling", polling_interval_value: 4_000}) do
      turbo_frame_tag(
        TrafficSettingsController::STATUS_FRAME, target: "_top",
        src: traffic_settings_status_path(params: {server: @form.server_key}.compact)
      ) { render Components::Traffic::SyncStatus.new(form: @form) }
    end
  end
end
