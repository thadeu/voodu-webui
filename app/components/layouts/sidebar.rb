# frozen_string_literal: true

# Components::Layouts::Sidebar — left rail with two width modes on
# vmd+ viewports:
#
#   EXPANDED  — 232px. Brand (logo + "Clowk Voodu"), Servers section
#               with full name + IP, Navigation with labels + badges,
#               collapse toggle in the footer.
#
#   COLLAPSED — 56px. Logo only, server list shows 2-letter avatars
#               with a status-colored background, nav shows icons only
#               (badges still bubble out), expand toggle in the footer.
#
# Stacked regions (top → bottom):
#
#   1. Brand     — voodu logo + "Clowk Voodu" wordmark (wordmark hides
#                  when collapsed)
#   2. Servers   — list of registered VPSs. Expanded: StatusDot + name
#                  + meta. Collapsed: 2-letter avatar tile bg-tinted
#                  by status (green online, amber restarting, red
#                  failure).
#   3. Navigation — Overview / Pods / Logs / Metrics / Alerts /
#                  Settings. Active item gets the purple-tinted
#                  background + accent border. Labels hide when
#                  collapsed; alert badge stays bubbled top-right
#                  of the icon.
#   4. Footer    — single collapse/expand chevron toggle.
#
# State persists in localStorage via SidebarCollapseController. State
# is communicated to children via Tailwind's `vmd:group-data-[collapsed]`
# variants on the aside root — no per-child JS, no Phlex branching.
class Components::Layouts::Sidebar < Components::Base
  # Nav is split into two groups. The :path key maps to a route HELPER name
  # (resolved at render-time against the current request's org_id + server_key
  # via ApplicationController#default_url_options) — helpers not literal strings,
  # so a route rename is a one-line routes.rb change.
  #
  # SERVER_NAV — scoped to THE CURRENT server (overview/pods/logs/settings read
  # one server). ORG_NAV — org-level surfaces that span every server in the org
  # (Metrics + Alerts became cross-server in M2/M3), so they sit in their own
  # group under an "Org" heading.
  SERVER_NAV = [
    {id: :overview, label: "Overview", icon: :Squares2x2Outline, path: :server_root},
    {id: :pods, label: "Pods", icon: :CubeOutline, path: :pods},
    # Logs lands on Analytics (the primary surface); `active_prefix`
    # keeps the item highlighted across the whole /logs/* family
    # (Analytics AND Follow), since the href no longer equals the prefix.
    {id: :logs, label: "Logs", icon: :DocumentTextOutline, path: :logs_analytics, active_prefix: :logs},
    # After Logs, before Plugins: logs say what the box printed, activity says
    # what somebody did to it, and the two are read together — a spike in one
    # is explained by a row in the other.
    {id: :activity, label: "Activity", icon: :ClockOutline, path: :activity},
    # Between Logs and Settings deliberately: plugins are what this server can
    # do, which sits closer to what you watch it doing than to how it is
    # configured.
    # `capability` on the three below for the reason spelled out over ORG_NAV:
    # the endpoint refuses either way, and a member clicking these got "You
    # need admin access to do that" — a toast for a door we drew ourselves.
    # Settings reveals the PAT, Plugins installs code on the box, and Alerts
    # is admin-only end to end.
    {id: :plugins, label: "Plugins", icon: :PuzzlePieceOutline, path: :plugins,
     capability: :manage_servers},
    # `entitlement` and not only `capability`: an admin on a plan without the
    # deploy plane holds manage_deploys and still cannot reach the screen, so
    # the capability alone would draw a door that answers "not part of this
    # plan". Both are asked here because the endpoint asks both.
    {id: :deploys, label: "Deploys", icon: :RocketLaunchOutline, path: :deploys_repositories,
     active_prefix: :deploys,
     capability: :manage_deploys, entitlement: :deploy_plane?},
    {id: :settings, label: "Settings", icon: :Cog6ToothOutline, path: :settings,
     capability: :reveal_pat}
  ].freeze

  # `org_only` — the route takes :org_id and no :server_key. Passing one anyway
  # would not fail; the helper appends it as a query string (?server_key=…),
  # which is noise in the URL bar and in every log line.
  #
  # `capability` — drawn only when the role holds it. The endpoint refuses
  # either way; this keeps the sidebar from offering a door that answers "you
  # need admin access".
  ORG_NAV = [
    {id: :metrics, label: "Metrics", icon: :ChartBarOutline, path: :metrics},
    {id: :traffic, label: "Traffic", icon: :GlobeAltOutline, path: :traffic},
    {id: :alerts, label: "Alerts", icon: :BellOutline, path: :alerts, badge: :alerts_count,
     capability: :read_org_surfaces},
    {id: :members, label: "Members", icon: :UsersOutline, path: :org_members,
     org_only: true, capability: :invite_member, clowk_only: true}
  ].freeze

  # PLUGIN_NAV — pages a plugin brings to the CURRENT server: each one reads the
  # plugin's own API (HEP3 captures, FreeSWITCH state; later e.g. Postgres
  # queries in flight and locks, Redis clients and memory). One group for all
  # of them, so a new plugin page is one line here, not a new section.
  #
  # `plugin` — drawn only when the server has that plugin installed. Each page
  # refuses without it (Hep3Controller#require_hep3_plugin!,
  # FswapiController#require_fswapi_plugin!), so the item and the door appear
  # and disappear together; with none installed the group draws nothing, not
  # even its heading.
  #
  # Not to be confused with Server → Plugins: that is where plugins are
  # installed; this is what the installed ones show.
  PLUGIN_NAV = [
    {id: :hep3, label: "HEP3", icon: :PhoneArrowUpRightOutline, path: :hep3, plugin: "hep3"},
    {id: :fswapi, label: "FreeSWITCH", icon: :PhoneOutline, path: :fswapi, plugin: "fswapi"}
  ].freeze

  # INSTALLATION_NAV — the container itself: what it is licensed for, and how
  # people prove who they are. Neither belongs to an org, and neither needs a
  # server. That is why they are their own group rather than guests in ORG_NAV:
  # /ops/* renders with no server selected, so the Server and Org groups
  # correctly draw nothing there — and these two vanished with them, on the very
  # screens they name.
  #
  # `global` — the route takes neither :org_id nor :server_key. Passing either
  # appends it as a query string, which is noise in the URL and in every log.
  INSTALLATION_NAV = [
    {id: :license, label: "License", icon: :KeyOutline, path: :ops_license,
     global: true, capability: :manage_account},
    {id: :sso, label: "SSO", icon: :LockClosedOutline, path: :ops_sso,
     global: true, capability: :manage_account}
  ].freeze

  def initialize(current_path: "/", servers: [], recent_servers: nil, current_server: nil)
    @current_path = current_path
    @servers = servers
    @recent_servers = recent_servers
    @current_server = current_server
  end

  def view_template
    aside(
      class: tokens(
        # Default (< 1100px): off-canvas drawer that slides in via the
        # mobile-nav controller. Lifts above content with a shadow.
        "fixed inset-y-0 left-0 z-50 w-[280px] max-w-[85vw] -translate-x-full transition-transform duration-200 shadow-2xl",
        # vmd+: in-flow rail with width animation. `vmd:relative` so
        # the collapse_handle can position absolutely against the
        # sidebar (rather than against some unintended ancestor).
        # `vmd:inset-auto` clears the mobile `inset-y-0 left-0`
        # offsets that don't apply once we're no longer fixed.
        #
        # `vmd:translate-none`, NOT `translate-x-0`: Tailwind 4 writes the
        # `translate` property, and any value but `none` — zero included —
        # makes this aside a stacking context. The nav tooltips are
        # `absolute z-50` inside it, so their z-index only ranked them
        # against each other, and the main content painted later in the
        # DOM covered them past the sidebar's edge (the logs page's sticky
        # column header is the one that showed it). `none` leaves the aside
        # in the page's context and the tooltips rank where they say.
        "vmd:relative vmd:inset-auto vmd:translate-none vmd:max-w-none vmd:z-auto vmd:shadow-none",
        "vmd:w-[232px] vmd:data-[collapsed]:w-[56px]",
        "vmd:transition-[width] vmd:duration-200 vmd:ease-out",
        # `group` so descendants can read [data-collapsed] via
        # group-data-* variants without per-child JS.
        "group",
        "flex flex-col border-r border-voodu-border bg-voodu-bg-2"
      ),
      data: {
        controller: "sidebar-collapse",
        mobile_nav_target: "sidebar",
        # Default to collapsed in the rendered HTML — JS expands on
        # connect() if localStorage says so. Avoids the "page loaded,
        # then sidebar visibly closes" flicker on every reload.
        # `vmd:` prefix on every group-data-[collapsed]:* descendant
        # keeps mobile unaffected: the off-canvas drawer still shows
        # the full sidebar regardless of this attribute.
        collapsed: ""
      },
      aria: {label: "Sidebar"}
    ) do
      # Turbo Stream subscription for the current server only — it is
      # the one row the sidebar draws, so its status dot flips live when
      # the state-sync job completes. The same channel also covers the
      # topbar status pill (the broadcast carries both targets).
      turbo_stream_from "server-state-#{@current_server.id}" if @current_server

      brand
      servers_section
      nav_section
      div(class: "flex-1")
      collapse_footer
      collapse_handle
    end
  end

  private

  # brand — logo + "Clowk Voodu" wordmark. Wordmark collapses; logo
  # stays. Padding shifts to center the logo when collapsed.
  def brand
    div(
      class: tokens(
        # voodu-dark + bg-voodu-bg — the brand cell aligns with the
        # (always-dark) topbar at h-14, so we pin it dark too. That makes
        # the top strip one continuous dark bar (logo + topbar) in light
        # mode, AWS-style, while the nav below stays themed. No-op in dark
        # mode (the force-dark scope only matches under light).
        #
        # -mr-px: the aside's themed right border would otherwise show as
        # a light seam alongside this dark cell (between logo and topbar).
        # The 1px negative margin lets the dark bg paint over that border
        # for the h-14 strip only; the border stays themed below the nav.
        "voodu-dark relative z-10 flex items-center gap-2.5 px-3.5 h-14 -mr-px border-b border-voodu-border bg-voodu-bg shrink-0 shadow-voodu-header",
        "vmd:group-data-[collapsed]:px-0 vmd:group-data-[collapsed]:justify-center vmd:group-data-[collapsed]:gap-0"
      )
    ) do
      # The mark is the way home. Every dashboard trains you to click it, and
      # this one did nothing — so a page with no breadcrumb back (the registry,
      # members, onboarding) had no obvious exit.
      a(
        href: root_path(org_id: nil, server_key: nil),
        class: "flex items-center gap-2.5 min-w-0 no-underline",
        title: "Clowk Voodu — home"
      ) do
        render img(
          src: "/mark-mint.svg",
          alt: "Clowk Voodu",
          class: "h-8 w-auto"
        )

        div(class: "flex flex-col leading-tight flex-1 min-w-0 overflow-hidden vmd:group-data-[collapsed]:hidden") do
          span(class: "font-semibold text-[14px] text-voodu-text tracking-tight whitespace-nowrap") { "Clowk Voodu" }
        end
      end
    end
  end

  def servers_section
    div(class: "flex flex-col gap-1.5 px-2.5 pt-3.5 vmd:group-data-[collapsed]:px-1.5") do
      # Section header (label + count + add button) hides entirely
      # when collapsed — the rail isn't wide enough to read it.
      div(class: "flex items-center justify-between px-2 pt-1 pb-0.5 vmd:group-data-[collapsed]:hidden") do
        span(class: "inline-flex items-baseline gap-1.5") do
          span(class: "text-[10.5px] font-semibold uppercase tracking-[0.06em] text-voodu-muted") { "Servers" }
          if @servers.any?
            span(class: "font-voodu-mono text-[10.5px] text-voodu-muted-2") { "(#{@servers.size})" }
          end
        end
        if add_server_href
          a(
            href: add_server_href,
            class: "inline-flex items-center justify-center w-5 h-5 text-voodu-muted hover:text-voodu-text hover:bg-voodu-surface-2",
            aria: {label: "Add server"}
          ) do
            render Icon::PlusOutline.new(class: "w-3 h-3")
          end
        end
      end

      # Only the selected server + "See all servers". The topbar switcher
      # already lists every server; a second list here read as a rival
      # picker and pushed the nav down.
      if recent_servers_to_render.empty?
        empty_servers
      else
        div(class: "flex flex-col gap-px") do
          server_row(@current_server) if @current_server
          see_all_link
        end
      end
    end
  end

  def recent_servers_to_render
    return @recent_servers if @recent_servers

    begin
      recent_servers
    rescue NoMethodError
      @servers
    end
  end

  # see_all_link — when collapsed becomes an icon-only square so the
  # "manage servers" affordance never disappears.
  def see_all_link
    a(
      href: see_all_href,
      title: "See all servers",
      class: tokens(
        "flex items-center gap-2.5 p-2 min-h-9 border border-transparent text-[12px] text-voodu-text-2",
        "hover:bg-voodu-hover hover:text-voodu-text transition-colors",
        "vmd:group-data-[collapsed]:justify-center vmd:group-data-[collapsed]:p-1.5 vmd:group-data-[collapsed]:min-h-0"
      )
    ) do
      render Icon::ServerStackOutline.new(class: "w-3.5 h-3.5 text-voodu-muted shrink-0")
      span(class: "flex-1 min-w-0 truncate vmd:group-data-[collapsed]:hidden") { "See all servers" }
      span(class: "vmd:group-data-[collapsed]:hidden") do
        render Icon::ArrowRightOutline.new(class: "w-3 h-3 text-voodu-muted shrink-0")
      end
    end
  end

  def empty_servers
    div(class: "px-2 py-3 text-[11px] text-voodu-muted-2 vmd:group-data-[collapsed]:hidden") do
      plain "no servers yet."
      br
      if add_server_href
        a(href: add_server_href, class: "text-voodu-link hover:underline") { "add one →" }
      end
    end
  end

  # server_row — two visual modes:
  #
  #   Expanded:  [● dot] [name + host meta]
  #   Collapsed: [2-letter avatar with status-tinted background]
  #
  # Collapsed, the avatar is two letters, so a drawn tooltip carries the
  # name, host and status. No `title`: the OS tip would pop a second, plainer
  # copy under the drawn one.
  def server_row(server)
    # `group/nav`, same reason as nav_item: the bare `group` is the aside's
    # collapsed state, and hovering this row must not read as hovering it.
    div(class: "relative group/nav") do
      server_link(server)
      server_tooltip(server)
    end
  end

  def server_link(server)
    selected = @current_server && server.id == @current_server.id
    status = (server.status || :stopped).to_sym
    letters = avatar_letters_for(server.name)

    a(
      href: server_root_path(org_id: server.org.short_id, server_key: server.key),
      "aria-label": "#{server.name} · #{server.host} · #{status}",
      class: tokens(
        "flex items-center gap-2.5 p-2 min-h-11 border transition-colors",
        "vmd:group-data-[collapsed]:justify-center vmd:group-data-[collapsed]:p-1 vmd:group-data-[collapsed]:min-h-0 vmd:group-data-[collapsed]:gap-0",
        # Selected row: accent bg + border in EXPANDED state only.
        # When collapsed, the avatar tile itself carries the accent
        # tint — doubling them (row bg + avatar bg both purple)
        # reads as two stacked highlights.
        selected ? "bg-voodu-accent-dim border-voodu-accent-line vmd:group-data-[collapsed]:bg-transparent vmd:group-data-[collapsed]:border-transparent" : "border-transparent hover:bg-voodu-hover"
      )
    ) do
      # Status dot — expanded view only. DOM id is the Turbo
      # Stream broadcast target. The state ingest re-renders
      # this span on every sync result and the dot flips live
      # without a page refresh. See
      # the state ingest, which broadcasts after every poller digest.
      span(
        id: "server-status-dot-#{server.id}",
        class: "shrink-0 vmd:group-data-[collapsed]:hidden"
      ) do
        render Components::UI::StatusDot.new(status: status)
      end

      # Name + meta — expanded view only.
      div(class: "min-w-0 flex-1 flex flex-col leading-tight vmd:group-data-[collapsed]:hidden") do
        span(
          class: tokens(
            "font-voodu-mono text-[12.5px] truncate",
            selected ? "font-semibold text-voodu-accent-2" : "font-medium text-voodu-text"
          )
        ) { server.name }

        span(class: "font-voodu-mono text-[10.5px] text-voodu-muted truncate") do
          count = server.pods_count
          suffix = count.nil? ? "— pods" : "#{count} pods"
          "#{server.host} · #{suffix}"
        end
      end

      # Avatar — collapsed view only. Background + text tinted by
      # status; subtle inset border so it reads against the rail bg.
      # When this row is the currently selected server, the avatar
      # gets an accent (purple) override — the topbar already shows
      # its live status, and the accent matches the row's expanded
      # selected state for consistent "this is where you are" cue.
      span(
        class: "hidden vmd:group-data-[collapsed]:inline-flex relative items-center justify-center w-8 h-8 font-voodu-mono text-[10.5px] font-semibold uppercase tracking-tight",
        style: avatar_style_for(status, selected: selected),
        aria: {hidden: "true"}
      ) do
        plain letters

        orbit_border if selected
      end
    end
  end

  # server_tooltip — collapsed only; expanded, the row already shows the name
  # and host. Status is the value at render time (the live dot lives in the
  # row; a second element with its broadcast id would split the updates).
  def server_tooltip(server)
    status = (server.status || :stopped).to_sym

    render Components::UI::Tooltip.new(
      group: "nav",
      visible_when: "hidden vmd:group-data-[collapsed]:block"
    ) do
      span(class: "flex flex-col gap-0.5 py-0.5") do
        span(class: "font-voodu-mono text-[12px] font-semibold text-voodu-text") { server.name }
        span(class: "font-voodu-mono text-[11px] text-voodu-muted") { server.host.to_s }

        span(class: "inline-flex items-center gap-1.5 text-[11px] text-voodu-text-2") do
          render Components::UI::StatusDot.new(status: status)
          plain status.to_s.capitalize
        end
      end
    end
  end

  # orbit_border — dashed ring around the selected avatar in the collapsed
  # rail. With the server list gone the tile sits alone above the nav and
  # read as one more nav icon; the ring marks it as "the server you are on".
  # An SVG rect, not a CSS dashed border: a border cannot move its dashes,
  # and rotating the whole box would spin the square itself.
  def orbit_border
    svg(viewBox: "0 0 36 36", class: "voodu-orbit-border absolute -inset-0.5 pointer-events-none", "aria-hidden": "true") do |s|
      s.rect(x: "0.5", y: "0.5", width: "35", height: "35", fill: "none", pathLength: "100")
    end
  end

  # avatar_letters_for — first two alphanumeric characters of the
  # name, uppercased. Strips separators so "local-debian" reads as
  # "LO" and "fsw-esl" as "FS", matching what the operator naturally
  # parses as the start of the name.
  def avatar_letters_for(name)
    name.to_s.gsub(/[^a-zA-Z0-9]/, "")[0, 2].to_s.upcase
  end

  # avatar_style_for — status → background + text + inset-border
  # tint. Mirrors the palette StatusDot uses so the two
  # representations of "this server is X" agree on color.
  #
  # selected — when this is the currently-active navigation server,
  # the accent (purple) overrides the status tint. Rationale: the
  # topbar already surfaces the LIVE status of the active server
  # (the green "Online" pill in the screenshots), so repeating it
  # on the sidebar avatar is noise. The accent here mirrors the
  # expanded-state's accent border so collapsed/expanded both read
  # as "this is your active context" without ambiguity.
  def avatar_style_for(status, selected: false)
    # Selected: the tinted tile the active nav item uses (accent-dim fill,
    # accent-2 letters). It was a solid accent fill with white letters, which
    # is too low-contrast to read the two letters; the dashed orbit ring now
    # marks the selection, so the tile no longer needs the solid fill.
    if selected
      return "background: var(--voodu-accent-dim); color: var(--voodu-accent-2); " \
             "box-shadow: inset 0 0 0 1px var(--voodu-accent-line);"
    end

    # Unselected: NO fill (transparent) so it recedes against the active tile.
    # Status still tints the letters + a faint border, so a down/restarting
    # server is still legible at a glance without an expand.
    color, border =
      case status
      when :online, :running then ["var(--voodu-green)", "color-mix(in srgb, var(--voodu-green) 30%, transparent)"]
      when :restarting then ["var(--voodu-amber)", "color-mix(in srgb, var(--voodu-amber) 30%, transparent)"]
      when :offline, :error then ["var(--voodu-red)", "color-mix(in srgb, var(--voodu-red) 30%, transparent)"]
      else ["var(--voodu-muted)", "var(--voodu-border)"]
      end

    "background: transparent; color: #{color}; box-shadow: inset 0 0 0 1px #{border};"
  end

  # The Server and Org groups need a server to point at; the Installation group
  # does not, and used to be dropped along with them — leaving /ops/* with an
  # empty sidebar and no way across to its sibling screen.
  def nav_section
    nav(
      class: "flex flex-col gap-3.5 px-2.5 pt-3.5 vmd:group-data-[collapsed]:px-1.5",
      aria: {label: "Primary"}
    ) do
      if nav_server_key
        nav_group("Server", SERVER_NAV)
        nav_divider
      end

      # The Org group used to live inside the branch above, which tied it to a
      # SERVER being selected. Metrics and Alerts do need one — they are drawn
      # per server. Members does not: it is the org's list of people, and its
      # route carries no :server_key at all.
      #
      # The cost of that pairing was the whole invitation flow. A new account
      # has no servers, so the owner landed on /servers with a sidebar holding
      # nothing but License, and no way to reach Members from anywhere — they
      # could not add the person who would have helped them add a server. It
      # was not an error message, it was an absence, which is why it read as
      # "nothing happens" rather than as a refusal.
      if nav_org_id
        nav_group("Org", org_nav_items)
        nav_divider
      end

      # Per server, like the Server group: the plugins live on the box.
      if nav_server_key && PLUGIN_NAV.any? { |item| nav_permitted?(item) }
        nav_group("Plugins", PLUGIN_NAV)
        nav_divider
      end

      nav_group("Installation", installation_nav)
    end
  end

  # Per-server items drop out when no server is selected; org-level ones stay.
  # nav_group returns nothing when the result is empty, so an org with neither
  # draws no heading.
  def org_nav_items
    return ORG_NAV if nav_server_key

    ORG_NAV.select { |item| item[:org_only] }
  end

  # SSO is the installation's question, and on the hosted service the
  # installation is not the customer's. The screen itself refuses there
  # (Ops::SsoController#refuse_on_hosted); this keeps the sidebar from
  # advertising a door that answers with a redirect.
  #
  # License stays: on hosted that screen is where a customer activates the plan
  # they bought, which is very much theirs.
  def installation_nav
    return INSTALLATION_NAV unless Current.unlimited?

    INSTALLATION_NAV.reject { |item| item[:id] == :sso }
  end

  # nav_divider — a short rule between the Server + Org blocks, shown ONLY when
  # the sidebar is collapsed (icons-only) — expanded, the "Org" heading already
  # separates them. display:none while expanded, so it reserves no flex gap.
  def nav_href(item)
    # server_key: nil explicitly — ApplicationController#default_url_options
    # injects it from request.path_parameters, so simply not passing one still
    # produces ?server_key=… on a route that has no such segment.
    # `global` — the route takes neither :org_id nor :server_key. Passing either
    # appends it as a query string, which is noise in the URL and in every log.
    return public_send("#{item[:path]}_path", org_id: nil, server_key: nil) if item[:global]
    return public_send("#{item[:path]}_path", org_id: nav_org_id, server_key: nil) if item[:org_only]

    public_send("#{item[:path]}_path", org_id: nav_org_id, server_key: nav_server_key)
  end

  def nav_divider
    div(class: "hidden vmd:group-data-[collapsed]:block border-t border-voodu-border w-7 mx-auto")
  end

  # nav_group — one labeled block of nav items. The heading hides when the
  # sidebar is collapsed (icons only); a thin divider-like gap (the nav's
  # `gap-3.5`) separates the Server + Org blocks.
  def nav_group(label, items)
    permitted = items.select { |item| nav_permitted?(item) }
    return if permitted.empty?

    div(class: "flex flex-col gap-1.5") do
      div(class: "px-2 pb-0.5 vmd:group-data-[collapsed]:hidden") do
        span(class: "text-[10.5px] font-semibold uppercase tracking-[0.06em] text-voodu-muted") { label }
      end
      div(class: "flex flex-col gap-px") do
        permitted.each { |item| nav_item(item) }
      end
    end
  end

  def nav_server_key
    nav_server&.key
  end

  # see_all_href — where "See all servers" points.
  #
  # servers_path is /:org_id/servers, and the org comes from the URL — which the
  # installation screens do not carry, so the helper raised UrlGenerationError
  # the moment this list had anything in it to see. all_servers_path is the
  # org-less door built for exactly this (servers#redirect_to_org resolves one
  # server-side); the direct path is kept where an org IS known, to save the hop.
  def see_all_href
    org_id = nav_org_id || manageable_org&.short_id
    return all_servers_path if org_id.nil?

    servers_path(org_id: org_id, server_key: nil)
  end

  # add_server_href — where "+ Add server" points, or nil.
  #
  # new_server_path is /:org_id/servers/new, and default_url_options fills
  # :org_id in only when the URL already carries one. The /ops/* screens render
  # this same chrome with no org in their path, so the helper raised
  # UrlGenerationError and took the whole page down — a 500 on the license
  # screen an operator had just paid to use.
  #
  # Resolved the way every other nav link already resolves it (nav_org_id),
  # then falling back to an org this person may actually manage. Nil when there
  # is none, and the control is then omitted: a "+" that raises is worse than
  # no "+".
  # Nil for anybody who may not register one, which is the question
  # ServersController asks before letting `new` through: do they administer any
  # org at all. The picker offered this "+" to members, and the page it opened
  # refused them — this control and the registry's own button are the two doors
  # to the same form, and only one of them was gated.
  #
  # With an org in the nav, the question is about THAT org: a member of it who
  # owns a workspace elsewhere is not offered a "+" here, because the form it
  # opens cannot register into the org they are looking at. Without one (the
  # /ops/* screens) it falls back to an org they may manage.
  def add_server_href
    return @add_server_href if defined?(@add_server_href)

    org_id = if nav_org
      nav_org_id if allowed_in?(nav_org, :manage_servers)
    elsif administrable_orgs.exists?
      manageable_org&.short_id
    end

    @add_server_href = org_id && new_server_path(org_id: org_id, server_key: nil)
  end

  # nav_org_id — the org short_id for the nav's server-scoped path helpers (M1
  # routes are `/:org_id/:server_key/…`, so every per-server link needs it).
  # Derived from the server the nav points at, so on the server-less /servers
  # page (no current_org) the links still resolve to that server's org.
  # The org the nav points at, and the ONE place that decides it. Off the
  # selected server when there is one, off the URL when there is not —
  # /:org_id/servers names an org perfectly well without naming a server.
  #
  # It used to be derived from the server in three separate places (the id for
  # building hrefs, the id for the active check, and the org for the capability
  # check), so an org with no server was invisible to all three at once. Every
  # caller reads this now: getting the fallback right in two of three would
  # have produced a link that renders and then refuses.
  def nav_org
    nav_server&.org || current_org
  end

  def nav_org_id
    nav_org&.short_id
  end

  # nav_item — collapsed view: icon centered, label hidden, badge
  # bubbled top-right of the icon. Expanded view: icon + label +
  # right-aligned badge as before.
  # Against the org the NAV points at, not the one in the URL. On /servers there
  # is no :org_id, so Current.role is nil there and `allowed?` would hide
  # Members from the org's own owner — which is exactly what it did.
  # `clowk_only` — the screen only means something when people sign in as
  # themselves. In anonymous mode there is one operator and no second person to
  # invite, so the door would open onto a table with a single permanent row.
  def nav_permitted?(item)
    return false if item[:clowk_only] && !clowk_enabled?
    return false if item[:entitlement] && !entitlements.public_send(item[:entitlement])
    return false if item[:plugin] && !nav_server&.plugin_installed?(item[:plugin])
    return true if item[:capability].nil?

    # A container-wide screen has no org of its own, but the sidebar is drawn
    # beside one whenever the URL names it — and that is the org the question
    # is about. On the hosted tier an admin invited into somebody else's org
    # owns a workspace elsewhere, so "may they manage an account anywhere" is
    # yes, and License appeared while they browsed the org that invited them:
    # a door labeled as that org's license, opening onto their own. Inside an
    # org, only its owner sees it. With no org in the URL (/ops/*, the
    # org-less registry) it falls back to the org-less question the endpoint
    # itself enforces, or the license screen could not be reached from itself.
    if item[:global]
      return allowed_in?(nav_org, item[:capability]) if nav_org
      return allowed_anywhere?(item[:capability])
    end

    allowed_in?(nav_org, item[:capability])
  end

  def nav_item(item)
    active = nav_active?(item)
    icon_klass = Icon.const_get(item[:icon])
    badge_count = nav_badge_count(item[:badge])
    href = nav_href(item)

    # Wrapped so the collapsed tooltip has something to position against.
    #
    # `group/nav` and NOT a bare `group`: the aside already owns the unnamed
    # one, and that is what every `group-data-[collapsed]:*` on this page reads.
    # Reusing it here would make each item's hover look like the whole
    # sidebar's, and the tooltip would appear on all of them at once.
    div(class: "relative group/nav") do
      nav_link(item, active, icon_klass, badge_count, href)
      nav_tooltip(item[:label])
    end
  end

  # nav_tooltip — the label, drawn, and ONLY while collapsed.
  #
  # The OS tooltip `title` gives waits about a second and renders in the
  # desktop's style. A collapsed sidebar is nine identical-looking icons where
  # the label is the only thing telling them apart, so a second per guess is
  # the difference between a rail somebody uses and one they expand again.
  #
  # Drawn only when collapsed, because expanded the label is right there — a
  # tooltip repeating visible text is noise that follows the cursor.
  def nav_tooltip(label)
    render Components::UI::Tooltip.new(
      label: label, group: "nav",
      visible_when: "hidden vmd:group-data-[collapsed]:block"
    )
  end

  def nav_link(item, active, icon_klass, badge_count, href)
    a(
      href: href,
      title: item[:label],
      # The accessible NAME, and it has to be here rather than left to the
      # visible span: that span is `display: none` when collapsed, and a
      # display-none node is out of the accessibility tree — so the name would
      # vanish exactly when the icon is alone. The drawn tooltip is aria-hidden
      # decoration; see Components::UI::Tooltip.
      "aria-label": item[:label],
      "aria-current": (active ? "page" : nil),
      class: tokens(
        "flex items-center gap-2.5 p-2 min-h-10 text-[13px] border transition-colors",
        "vmd:group-data-[collapsed]:justify-center vmd:group-data-[collapsed]:p-2 vmd:group-data-[collapsed]:min-h-0 vmd:group-data-[collapsed]:gap-0",
        active ? "bg-voodu-accent-dim text-voodu-accent-2 border-voodu-accent-line font-medium" : "border-transparent text-voodu-text-2 hover:bg-voodu-hover hover:text-voodu-text"
      )
    ) do
      # Icon wrapper — relative so the collapsed badge can position
      # itself against the icon when there's no label to sit beside.
      span(class: "relative inline-flex shrink-0") do
        render icon_klass.new(class: "w-4 h-4 shrink-0")

        # Collapsed-state badge — small dot in the top-right of the
        # icon, visible only when the sidebar is collapsed. The
        # id-bearing wrapper ALWAYS renders (even at count 0) so the
        # AlertsLive broadcast has a stable `update` target; the
        # NavBadge inside renders nothing when nothing is firing.
        if item[:badge] && nav_server
          span(id: "alerts-badge-dot-#{nav_server.id}") do
            render Components::Alerts::NavBadge.new(count: badge_count, variant: :dot)
          end
        end
      end

      span(class: "flex-1 min-w-0 truncate text-left vmd:group-data-[collapsed]:hidden") { item[:label] }

      # Expanded-state badge — inline right-aligned pill. Hidden when
      # collapsed (the icon badge takes over). Same always-rendered
      # wrapper contract as the dot above.
      if item[:badge] && nav_server
        span(id: "alerts-badge-pill-#{nav_server.id}", class: "vmd:group-data-[collapsed]:hidden") do
          render Components::Alerts::NavBadge.new(count: badge_count, variant: :pill)
        end
      end
    end
  end

  # Firing count for the server the nav links point at. Scoped to ONE
  # server on purpose — the sidebar nav is per-server context; other
  # servers' incidents surface on their own pages (cross-server
  # roll-up is an explicit non-goal for v1).
  def nav_badge_count(key)
    return nil unless key
    return nil if nav_server.nil?

    case key
    when :alerts_count then AlertRule.firing_count_for(nav_server.id)
    end
  end

  def nav_server
    @current_server || @servers.first
  end

  def nav_active?(item)
    # Built the same way nav_href builds it. Passing org_id/server_key to a
    # route that takes neither appends them as a query string, so the comparison
    # was "/ops/license" against "/ops/license?org_id=…" — never equal, and the
    # item never lit up on its own page.
    return @current_path == nav_href(item) if item[:global]

    return @current_path == public_send("#{item[:path]}_path", org_id: nav_org_id, server_key: nav_server_key) if item[:path] == :server_root

    # The same server_key: nil that nav_href passes, for the same reason, and
    # missing here is why Members never lit up on its own page: the href was
    # "/acmeorg1/members" and the prefix built here was
    # "/acmeorg1/members?server_key=alpha", so start_with? was false on every
    # request. Anything org_only has to be built both times the same way.
    route = item[:active_prefix] || item[:path]
    prefix = if item[:org_only]
      public_send("#{route}_path", org_id: nav_org_id, server_key: nil)
    else
      public_send("#{route}_path", org_id: nav_org_id, server_key: nav_server_key)
    end
    @current_path.start_with?(prefix)
  end

  # collapse_footer — explicit chevron button at the bottom of the
  # sidebar. Kept alongside the edge handle so operators have BOTH
  # affordances: the visible button (discoverability) AND the edge
  # rail (NR / Linear style, snappier for repeat use). Both toggle
  # the same controller action.
  #
  # The chevron's `transform` rotates 180° when the sidebar is
  # collapsed so a single icon serves both states (Left points to
  # collapse → expanded; Right points to expand → collapsed).
  def collapse_footer
    div(class: "hidden vmd:flex border-t border-voodu-border shrink-0 p-2 vmd:group-data-[collapsed]:justify-center") do
      button(
        type: "button",
        title: "Toggle sidebar",
        "aria-label": "Toggle sidebar",
        data: {action: "click->sidebar-collapse#toggle"},
        class: tokens(
          "inline-flex items-center justify-center w-8 h-8",
          "text-voodu-muted hover:text-voodu-text hover:bg-voodu-surface-2",
          "transition-colors"
        )
      ) do
        span(
          data: {sidebar_collapse_target: "icon"},
          class: "inline-flex transition-transform duration-200"
        ) do
          render Icon::ChevronDoubleLeftOutline.new(class: "w-3.5 h-3.5")
        end
      end
    end
  end

  # collapse_handle — thin clickable rail on the right edge of the
  # sidebar that toggles the collapsed state. Borrowed from the
  # New Relic / Linear pattern: a subtle vertical line that becomes
  # accent-colored on hover, with a tooltip ("Collapse" / "Expand")
  # appearing to the right.
  #
  # Coexists with the footer button; they target the same controller
  # action. Operator gets two affordances — the obvious one in the
  # footer for first-time discovery, the quick edge rail for power
  # use. Cost: one extra DOM node + a few classes.
  #
  # Vertical position: top-[40%] rather than top-1/2 so the handle
  # sits roughly in line with the middle of the Navigation section
  # (between Pods and Logs items in a typical layout), instead of
  # the geometric center of the sidebar (which falls below the nav
  # in the empty spacer region — visually "floating" and easy to
  # miss).
  #
  # Only renders at vmd+ — below the breakpoint the sidebar is an
  # off-canvas drawer driven by the hamburger; an edge handle would
  # conflict with the swipe-to-close gesture.
  def collapse_handle
    div(
      aria: {hidden: "true"},
      class: tokens(
        "hidden vmd:block",
        # Absolute against the sidebar (vmd:relative). Anchored at
        # 40% from top so it lands inside the Navigation section
        # rather than the empty spacer below it.
        #
        # `-right-3` shifts the container 12px past the sidebar's
        # right border, putting the visible line in the gutter
        # OUTSIDE the sidebar — clears the active nav item's right
        # border zone, avoiding the visual conflict where a hovered
        # handle line could be misread as part of the selected nav
        # item's outline.
        "absolute top-[40%] -translate-y-1/2 -right-3",
        "h-20 w-3 z-10",
        # Named group so the line + tooltip can react to hover
        # without colliding with the outer `group` that owns
        # the collapsed/expanded state.
        "group/handle"
      )
    ) do
      button(
        type: "button",
        "aria-label": "Toggle sidebar",
        data: {action: "click->sidebar-collapse#toggle"},
        class: tokens(
          "absolute inset-0",
          "flex items-center justify-center cursor-pointer",
          "focus:outline-none"
        )
      ) do
        # Visible line with three states:
        #   1. Mouse off sidebar    → transparent (invisible)
        #   2. Mouse over sidebar   → muted (discoverable hint)
        #   3. Mouse over the line  → accent + slightly larger
        #
        # `group-hover:` (no name) targets hover on the OUTER `group`
        # class on the aside — i.e. anywhere over the sidebar — so
        # the line surfaces as soon as the operator's cursor enters
        # the rail, not only when they happen to land on the 12px
        # edge container. `group-hover/handle:` (named) layers the
        # stronger accent state for landing on the line itself.
        span(
          aria: {hidden: "true"},
          class: tokens(
            "block h-12 w-px",
            "bg-transparent transition-all duration-150",
            "group-hover:bg-voodu-muted/50",
            "group-hover/handle:!bg-voodu-accent",
            "group-hover/handle:w-0.5 group-hover/handle:h-14"
          )
        )
      end

      # Tooltip — slides into view to the right of the handle on
      # hover. Two spans for the label so the same DOM serves both
      # states; vmd:group-data-[collapsed] (from the OUTER sidebar
      # group) swaps which one renders.
      span(
        class: tokens(
          "absolute left-full top-1/2 -translate-y-1/2 ml-3",
          "px-2.5 py-1 bg-voodu-surface-2 border border-voodu-border-2",
          "text-[11px] font-medium text-voodu-text whitespace-nowrap",
          "shadow-lg pointer-events-none z-20",
          "opacity-0 group-hover/handle:opacity-100",
          "transition-opacity duration-150"
        )
      ) do
        span(class: "vmd:group-data-[collapsed]:hidden") { "Collapse" }
        span(class: "hidden vmd:group-data-[collapsed]:inline") { "Expand" }
      end
    end
  end
end
