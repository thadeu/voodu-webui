# frozen_string_literal: true

# Components::Waf::Status — what the mode means, and where the rules are.
#
# A server that has them says so in one quiet line. Anything else gets a line of
# its own with the reason and the way out: "saved here" must never be read as
# "running there".
class Components::Waf::Status < Components::Base
  # state => [text, button, route]
  PROBLEMS = {
    "sending" => ["Sending the rules…"],
    "failed" => ["Refused: %s", "Try again", :retry_waf_path],
    "foreign" => ["Another console changed the rules there, so yours were not sent.", "Send mine", :retry_waf_path],
    "turned_off" => ["Turned off on the server with vd waf off. It gets your rules and runs none.", "Turn on", :turn_on_waf_path],
    "silent" => ["It does not answer. The rules it already has keep running, and changes wait."],
    "no_scope" => ["Its token has no traffic scope, so no rule can be sent."],
    "unsupported" => ["Voodu is too old there for the WAF. Update it."],
    "degraded" => ["Its router stopped the rules: %s"]
  }.freeze

  TONES = {"sending" => "text-voodu-blue", "failed" => "text-voodu-red", "degraded" => "text-voodu-red"}.freeze

  def initialize(data:)
    @data = data
  end

  def view_template
    name, text = WafPageData::MODES.fetch(@data.mode)

    div(class: "border border-voodu-border bg-voodu-surface text-[13px] leading-normal") do
      p(role: "status", class: "m-0 px-3.5 py-2.5 text-voodu-text-2") do
        strong(class: "font-semibold text-voodu-text") { name }
        plain " · #{text}"
        plain " Applied on #{applied.to_sentence}." if applied.any?
      end

      problems.each { |server, state, detail| problem(server, state, detail) }
      not_counting unless @data.counting?
    end
  end

  private

  def applied = @data.syncs.select { |server, sync| state_of(server, sync) == "applied" }.map { |server, _| server.name }

  def problems
    @data.syncs.filter_map { |server, sync|
      state = state_of(server, sync)

      [server, state, sync.degraded || sync.error] if PROBLEMS.key?(state)
    }
  end

  # A server that cannot be asked may have the rules or not: what this side
  # remembers would be a guess.
  def state_of(server, sync)
    return sync.state if sync.state == "none"

    setting = TrafficSetting.of(server)
    return "silent" if setting.state == "unreachable" || setting.silent?
    return setting.state if setting.state.in?(%w[no_scope unsupported])

    sync.degraded ? "degraded" : sync.state
  end

  def problem(server, state, detail)
    text, label, route = PROBLEMS.fetch(state)

    div(class: "flex flex-col vmd:flex-row vmd:items-center gap-1.5 vmd:gap-3 px-3.5 py-2.5 border-t border-voodu-border text-[12.5px]") do
      span(class: "font-medium text-voodu-text vmd:min-w-[120px]") { server.name }
      span(class: tokens("flex-1 min-w-0 break-words", TONES.fetch(state, "text-voodu-amber"))) { text.sub("%s", detail.to_s) }
      way_out(server, label, public_send(route)) if label && @data.manage?
    end
  end

  def way_out(server, label, href)
    form(method: "post", action: href, class: "shrink-0") do
      input(type: "hidden", name: "authenticity_token", value: form_authenticity_token)
      input(type: "hidden", name: "server", value: server.key)
      button(type: "submit", class: "inline-flex items-center min-h-10 vmd:min-h-0 text-[12.5px] text-voodu-link hover:underline cursor-pointer") { label }
    end
  end

  def not_counting
    p(class: "m-0 px-3.5 py-2.5 border-t border-voodu-border text-[12.5px] text-voodu-text-2") do
      plain "No server records its traffic, so rules work and the numbers below stay at zero. "
      a(href: traffic_settings_path, class: "text-voodu-link no-underline hover:underline") { "Collect traffic" } if allowed?(:manage_traffic)
    end
  end
end
