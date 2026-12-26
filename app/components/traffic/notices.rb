# frozen_string_literal: true

# Components::Traffic::Notices — the servers that are not sending traffic, why,
# and the one step that fixes it.
#
# Always above the numbers, never instead of them: a server that went quiet an
# hour ago still explains the 23 hours before that.
class Components::Traffic::Notices < Components::Base
  # kind => [tone, title, step, command]
  KINDS = {
    "off" => [:info, "Traffic is off on %s", "Turn it on, and the first requests show here in about a minute.", "vd traffic enable"],
    "no_scope" => [:warning, "The token of %s cannot read traffic", "Create one with the traffic scope there, and save it in the settings of the server.", "vd pat create --scope=read,actions,traffic"],
    "unsupported" => [:warning, "%s is too old for Traffic", "Update Voodu on that server to record traffic."],
    "router_outdated" => [:warning, "The router of %s is too old for Traffic", "Update the Caddy plugin there. Sites keep working meanwhile.", "vd plugins:install thadeu/voodu-caddy"],
    "unreachable" => [:warning, "%s does not answer", "The numbers below stop where it went quiet."],
    "silent" => [:warning, "%s is quiet", "The numbers below stop where it went quiet."],
    "waiting" => [:neutral, "Asking %s about its traffic", "This takes about a minute the first time."]
  }.freeze

  def initialize(data:)
    @data = data
  end

  def view_template
    return if @data.notices.empty?

    div(class: "flex flex-col gap-2") { cards }
  end

  private

  def cards
    @data.notices.group_by { |notice| notice[:kind] }.each { |kind, group| notice_card(kind, group) }
  end

  def notice_card(kind, group)
    tone, title, step, command = KINDS.fetch(kind)
    names = group.map { |notice| notice[:server].name }.to_sentence

    render Components::UI::Callout.new(tone: tone, title: agree(title, group).sub("%s", names)) do
      p(class: "m-0 text-[12.5px] leading-relaxed text-voodu-text-2") { [since(group), step].compact.join(" ") }
      command_line(command) if command
      configurations_link if kind == "off" && allowed?(:manage_traffic)
    end
  end

  # "netcup is quiet", "netcup and oci are quiet".
  def agree(title, group)
    return title if group.one?

    title.gsub(/%s (is|does)/, "%s is" => "%s are", "%s does" => "%s do")
      .sub("The token of %s", "The tokens of %s").sub("The router of %s is", "The routers of %s are")
  end

  def since(group)
    known = group.select { |notice| notice[:since] && notice[:kind].in?(%w[unreachable silent]) }
    return if known.empty?

    known.map { |notice|
      at = WebTime.strftime(notice[:since], "%b %-d, %H:%M")

      (group.size == 1) ? "No data since #{at}." : "#{notice[:server].name}: no data since #{at}."
    }.join(" ")
  end

  def configurations_link
    a(
      href: traffic_settings_path, data: {turbo_frame: "_top"},
      class: "inline-flex items-center min-h-10 vmd:min-h-0 text-[12.5px] text-voodu-link no-underline hover:underline"
    ) { "Or turn it on in Configurations" }
  end

  def command_line(command)
    div(class: "mt-1 flex items-center gap-2 min-w-0") do
      code(class: "font-voodu-mono text-[12px] text-voodu-text break-all") { command }
      render Components::UI::CopyButton.new(value: command, label: "Copy command")
    end
  end
end
