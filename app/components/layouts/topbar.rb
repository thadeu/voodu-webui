# frozen_string_literal: true

# Components::Layouts::Topbar — 56px header above content.
#
# Three responsive states (mirrors the inspiration):
#
#   < 1100px (mobile)
#     ☰ · name · pill ………… 🔍 · 25s↻
#     Region/uptime chips hidden. Search-box collapsed into an icon
#     button. Refresh chip drops "updated" + "ago".
#
#   1100–1279px (narrow desktop)
#     servers › name · pill · region · uptime ………… search · updated 25s ago
#     Same as full, but the search box drops its Cmd-K hint.
#
#   ≥ 1280px (full desktop)
#     servers › name · pill · region · uptime ………… search [⌘K] · updated 25s ago
class Components::Layouts::Topbar < Components::Base
  def initialize(current_server: nil, servers: [], updated_at: nil, uptime: nil)
    @current_server = current_server
    @servers = servers
    @updated_at = updated_at
    # uptime is the LIVE host uptime label, sourced from /system on
    # the Overview page. Other pages don't fetch /system, so they
    # pass nil and we fall back to the (stale) Server#uptime — until
    # those pages get their own snapshots, this keeps the chip
    # non-blank but operators know the Overview is the live source.
    @uptime = uptime
  end

  def view_template
    header(
      # min-w-0 lets children with `truncate` actually shrink; without
      # it flexbox happily lets a long server name push the right
      # cluster (search + updated pill) past the viewport edge.
      # voodu-dark — AWS-style fixed-dark topbar: force the dark palette
      # on this subtree so the bar stays dark even in light theme (see
      # `html[data-theme="light"] .voodu-dark` in theme.css).
      class: "voodu-dark relative z-10 flex h-14 items-center gap-2 vmd:gap-2.5 px-3.5 vmd:px-4 border-b border-voodu-border bg-voodu-bg flex-none min-w-0 shadow-voodu-header",
      role: "banner"
    ) do
      hamburger
      if @current_server
        server_breadcrumb
      else
        no_server_hint
      end

      # Spacer — only on desktop. On mobile the breadcrumb keeps its
      # `flex-1` and fills the space itself; adding a second flex-1
      # spacer here would split the row 50/50 and push the right
      # cluster off-screen (the bug we just fixed).
      div(class: "hidden vmd:block flex-1")
      search_box
      search_icon
      license_badge
      theme_toggle
      account_menu
    end
  end

  private

  # license_badge — which plan this installation runs on, on every page.
  #
  # Two words, because that is the question: is this the free tier or a bought
  # one. The states underneath are five, and the extra three are exceptions an
  # operator has to act on — so the WORD stays Free or Licensed and the color
  # and tooltip carry the rest. A license in grace still says Licensed because
  # the entitlements are still granted; a lapsed one says Free because they are
  # not, which is the fact that matters at a glance.
  #
  # Reads the license off `entitlements`, which the controller already memoised
  # for this request. LicenseToken.current verifies an RSA signature and queries
  # the database, and the topbar renders on every page — resolving it a second
  # time here would put that on every request in the app.
  #
  # Hidden below the breakpoint: the bar is already tight at 360px, and the
  # license screen carries the whole story anyway.
  def license_badge
    # Nothing to tell a hosted customer. This badge reports the health of the
    # INSTALLATION's license — ours, on the hosted service — and its two words
    # are Free and Licensed, neither of which describes anything they bought.
    # What they did buy is their plan, and the account menu carries that.
    return if Current.unlimited?

    state = LICENSE_BADGES[entitlements.license.status]
    return if state.nil?

    # Wrapped rather than given `hidden` directly: Badge's own class already
    # carries `inline-flex`, and both are the same CSS property — `.inline-flex`
    # is emitted AFTER `.hidden` in the compiled sheet, so it wins and the badge
    # would have stayed visible at 360px. The wrapper has no competing display
    # utility, so `hidden` applies alone below the breakpoint and the `vmd:`
    # variant (emitted after every base utility) takes over above it.
    div(class: "hidden vmd:flex items-center shrink-0") do
      # h-8 px-3 text-[12px] to sit at the height of the search box and the
      # theme button beside it — Badge's own px-2/text-[11px] are tuned for
      # inline use inside a table row. Both overrides set the same CSS property
      # Badge already sets, so both were checked against the compiled sheet
      # rather than assumed: .px-3 and .text-[12px] are emitted after their
      # smaller siblings and win. Overridden here rather than in Badge, which
      # every other screen uses at the smaller size.
      render Components::UI::Badge.new(
        variant: state[:variant],
        title: license_badge_title,
        class: "h-8 px-3 text-[12px]"
      ) { state[:label] }
    end
  end

  LICENSE_BADGES = {
    none: {label: "Free", variant: :neutral},
    valid: {label: "Licensed", variant: :accent},
    grace: {label: "Licensed", variant: :warning},
    lapsed: {label: "Free", variant: :danger},
    invalid: {label: "Free", variant: :danger}
  }.freeze

  def license_badge_title
    license = entitlements.license

    case license.status
    when :none then "Free tier — no license installed"
    when :valid then "Licensed to #{license.customer}"
    when :grace then "License for #{license.customer} expired — still granted, for now"
    when :lapsed then "License for #{license.customer} lapsed — back on the free tier"
    when :invalid then "License could not be verified — running as free tier"
    end
  end

  # account_menu — who you are, and the way out.
  #
  # A <details> rather than a Stimulus popover: one element, closes on Escape
  # and on click-outside for free, and it is the only floating thing in the bar.
  # The avatar comes from the Clowk claims mirrored onto the User; providers
  # that hand back none fall through to the initial.
  # Shown in anonymous mode too. It used to be hidden there — the reasoning was
  # that the address is a handle rather than a person, and that "Sign out" leads
  # to a door which is not the way in. Both still hold; neither is a reason to
  # withhold the whole menu. It also carries License and SSO, so hiding it left
  # a free-tier operator with no way to reach the license they had just bought.
  # Sign out is what goes, not the menu.
  def account_menu
    return if current_user.nil?

    details(class: "relative shrink-0", data: {controller: "details-dismiss"}) do
      summary(
        class: "list-none cursor-pointer inline-flex items-center justify-center shrink-0 " \
               "rounded-full ring-1 ring-voodu-border hover:ring-voodu-border-2",
        title: current_user.email,
        "aria-label": "Account"
      ) { avatar }

      account_dropdown
    end
  end

  def avatar
    render Components::UI::Avatar.new(
      url: current_user.avatar_url, name: current_user.display_name, size: :sm
    )
  end

  # The org the menu is drawn beside: the server's, or the one in the URL.
  def menu_org
    @current_server&.org || current_org
  end

  def account_dropdown
    div(class: "absolute right-0 top-9 z-50 w-56 flex flex-col " \
               "border border-voodu-border bg-voodu-surface shadow-lg") do
      div(class: "flex flex-col gap-0.5 px-3 py-2.5 border-b border-voodu-border") do
        span(class: "text-[12.5px] text-voodu-text truncate") { current_user.display_name }
        span(class: "text-[11px] text-voodu-muted font-mono truncate") { current_user.email }
        role_chip
      end

      # Same rule as the sidebar's Installation group (Sidebar#nav_permitted?):
      # with an org on the screen, its owner; with none, anybody who owns one.
      # An admin invited into another org owns a workspace elsewhere, and a
      # "License — free" row beside that org's name read as that org's plan.
      if menu_org ? allowed_in?(menu_org, :manage_account) : allowed_anywhere?(:manage_account)
        # org_id: nil explicitly — these routes take no org segment, so the
        # helper would otherwise append the current one as ?org_id=…, which is
        # noise in the URL bar and in every log line.
        account_link(ops_license_path(org_id: nil, server_key: nil), "License") { plan_badge }

        # Dropped on the hosted service along with the screen it opens. A row
        # that reports "SSO — clowk" and leads somewhere that redirects away is
        # worse than either keeping the screen or removing the row: it tells a
        # customer they have a setting, then refuses to show it to them.
        unless Current.unlimited?
          account_link(ops_sso_path(org_id: nil, server_key: nil), "SSO") { sso_badge }
        end
      end

      write_to_us_link

      sign_out_link

      build_row
    end
  end

  # Support by email, for everyone signed in. Only where this installation sends
  # mail (our cloud); a self-hosted install has no address of ours to write to.
  def write_to_us_link
    return unless Mailing.enabled?

    account_link(ops_contact_path(org_id: nil, server_key: nil), "Write to us")
  end

  # Anonymous mode has no sign-in to end: there is one local operator, the
  # perimeter decides who reaches the door, and offering a way out would only
  # promise a way back in that does not exist.
  def sign_out_link
    return unless clowk_enabled?

    a(
      href: clowk_sign_out_path,
      class: "px-3 py-2 text-[12.5px] text-voodu-text-2 hover:bg-voodu-surface-2 " \
             "hover:text-voodu-text border-t border-voodu-border"
    ) { "Sign out" }
  end

  # Which role you hold HERE — the org in the URL, not a property of the person.
  #
  # Worth the line because the same person is often owner of one org and member
  # of another, and every refusal they hit is decided by this word. Absent
  # rather than guessed on the org-less screens, where there is no org to hold a
  # role in and any value shown would be a different org's.
  def role_chip
    role = Current.role || unambiguous_role
    return if role.blank?

    render Components::UI::Badge.new(class: "self-start mt-1 capitalize") { role.to_s }
  end

  # The org-less screens (/ops/*) have no org in the URL for Current.role to
  # answer about, and that is where a free-tier operator spends their time — so
  # the chip would be missing exactly there. When every membership agrees, the
  # answer is unambiguous and worth showing; when they disagree there is nothing
  # honest to print, and the chip stays away rather than picking one.
  def unambiguous_role
    roles = (Current.user&.org_memberships&.active || []).map(&:role).uniq

    roles.first if roles.one?
  end

  # Which build this is, at the bottom where a footer belongs.
  #
  # Here rather than only in Settings because this is the menu someone already
  # has open when they are about to report something, and "which version" is
  # the first question back. Not a link: there is nothing to do with it except
  # read it out.
  def build_row
    div(class: "flex items-baseline justify-between gap-2 px-3 py-1.5 " \
               "border-t border-voodu-border text-[11px] text-voodu-muted") do
      span { "version" }
      span(class: "font-voodu-mono") { AppVersion.current }
    end
  end

  # Installation-wide settings belong in the account menu, which is where a
  # signed-in operator looks for anything that is not about the server in front
  # of them. They are in the sidebar too, and that is not redundancy: this menu
  # does not exist in anonymous mode, which is exactly the free tier that would
  # be going looking for the license screen.
  # Each row names its own current setting. Without it the menu offered two
  # doors and no way to tell whether either needed opening — "am I on the free
  # tier" and "does this installation ask anyone to sign in" is the reason
  # somebody opens them at all.
  def account_link(href, label_text, &badge)
    a(
      href: href,
      class: "flex items-center justify-between gap-2 px-3 py-2 text-[12.5px] " \
             "text-voodu-text-2 hover:bg-voodu-surface-2 hover:text-voodu-text"
    ) do
      span { label_text }
      badge&.call
    end
  end

  # What governs THIS viewer's limits, which is a different question on each
  # kind of installation — so the word comes from a different place on each.
  #
  # Self-hosted, the license on the box is the answer: free or enterprise.
  # Hosted, the box is `unlimited` and saying so would be true and useless — the
  # customer shares it with every other tenant and it caps nothing they have.
  # What caps them is the plan their account bought, so that is what shows.
  #
  # Both readings come off `entitlements`, which the controller already resolved
  # against the account in scope, so this word cannot disagree with the limits
  # actually in force — including inside a license's grace period, where the
  # entitlements are still granted and the word still says so.
  def plan_badge
    license = entitlements.license
    word = license.unlimited? ? entitlements.plan : license.tier

    render Components::UI::Badge.new(variant: entitlements.pro? ? :accent : :neutral) do
      word
    end
  end

  # Whether anyone is asked to prove who they are. "none" is not a failure: it
  # is the self-hosted default, where the perimeter authenticates and this app
  # is deliberately not a second door.
  def sso_badge
    render Components::UI::Badge.new(variant: clowk_enabled? ? :accent : :neutral) do
      clowk_enabled? ? "clowk" : "none"
    end
  end

  # theme_toggle — sun/moon quick switch. The initial theme is resolved
  # before paint by the inline script in application.html.erb (sets
  # html[data-theme]); theme_controller flips it on click + keeps the
  # icon in sync. Shows the icon for the theme you'd switch TO (sun in
  # dark, moon in light). The wrong-icon default (sun) is corrected by
  # the controller's connect() the instant it mounts.
  def theme_toggle
    button(
      type: "button",
      data: {controller: "theme", action: "click->theme#toggle"},
      title: "Toggle theme",
      "aria-label": "Toggle light / dark theme",
      class: "inline-flex items-center justify-center w-8 h-8 border border-voodu-border bg-voodu-surface text-voodu-text-2 hover:bg-voodu-surface-2 hover:text-voodu-text shrink-0"
    ) do
      span(data: {theme_target: "sun"}) { render Icon::SunOutline.new(class: "w-4 h-4") }
      span(data: {theme_target: "moon"}, hidden: true) { render Icon::MoonOutline.new(class: "w-4 h-4") }
    end
  end

  # Hamburger — visible only below 1100px. Triggers the mobile-nav drawer.
  def hamburger
    button(
      type: "button",
      class: "vmd:hidden inline-flex items-center justify-center w-9 h-9 border border-voodu-border bg-voodu-surface text-voodu-text-2 hover:bg-voodu-surface-2 shrink-0",
      data: {action: "click->mobile-nav#toggle"},
      aria: {label: "Open menu"}
    ) do
      render Icon::Bars3Outline.new(class: "w-4 h-4")
    end
  end

  def server_breadcrumb
    div(class: "flex items-center gap-2 vmd:gap-2.5 min-w-0 flex-1 vmd:flex-initial") do
      div(class: "flex items-center gap-1.5 min-w-0") do
        # Org switcher first — the server layer above servers. Then the
        # "servers ›" prefix (1100+) and the server switcher.
        if current_org
          org_switcher
          render Icon::ChevronRightOutline.new(class: "hidden vmd:inline w-2.5 h-2.5 text-voodu-muted")
        end

        span(class: "hidden vmd:inline text-voodu-muted text-[13px]") { "servers" }
        render Icon::ChevronRightOutline.new(class: "hidden vmd:inline w-2.5 h-2.5 text-voodu-muted")

        if @servers.size > 1
          server_switcher
        else
          span(class: "font-voodu-mono text-[13px] font-semibold text-voodu-text truncate") { @current_server.name }
        end
      end

      # DOM id = Turbo Stream broadcast target. State-sync job
      # re-renders this span on every sync (success → :online,
      # failure → :offline) and pushes it to the client without
      # a refresh, broadcast by the state ingest after every poller digest.
      span(id: "server-status-pill-#{@current_server.id}", class: "inline-flex") do
        render Components::UI::StatusPill.new(status: @current_server.status || :stopped)
      end

      # Chips collapse on < 1280px to keep the topbar single-line.
      # `updated` sits right after uptime now (was in the right cluster);
      # the topbar end keeps just search + theme toggle.
      span(class: "hidden vlg:contents") do
        region_chip
        chip("uptime", @uptime || @current_server.uptime)
        updated_pill if @updated_at
      end
    end
  end

  # org_switcher — the server selector, mirroring server_switcher but one
  # level up. Each row lands on that org's root (org_root redirects to the
  # org's first server). server_key:nil keeps the current server key out of
  # the org-switch URL (it belongs to a DIFFERENT org).
  # org_switcher — the org dropdown (switch orgs) + a "Manage orgs" action that
  # opens the org-manager overlay in place. Wrapped in the org-manager controller
  # (with its own Overlay sibling) so "Manage orgs" reaches it — the add-server
  # form's org-manager isn't on server pages, so there's no clash.
  def org_switcher
    div(class: "relative shrink-0", data: {controller: "org-manager"}) do
      div(class: "relative", data: {controller: "dropdown"}) do
        button(
          type: "button",
          class: "inline-flex items-center gap-1.5 text-[13px] font-semibold text-voodu-accent-2 hover:text-voodu-link min-w-0",
          data: {action: "click->dropdown#toggle"}
        ) do
          render Icon::BuildingOffice2Outline.new(class: "w-3.5 h-3.5 shrink-0")
          # Name hides on mobile (icon + chevron stay) so the org, server and
          # status pill don't collide in the narrow topbar — tap opens the list.
          span(class: "hidden vmd:inline truncate max-w-[140px]") { current_org.name }
          render Icon::ChevronDownOutline.new(class: "w-3 h-3 text-voodu-muted shrink-0")
        end

        div(
          hidden: true,
          data: {dropdown_target: "menu"},
          class: "absolute left-0 top-full mt-1 min-w-[220px] z-40 border border-voodu-border bg-voodu-surface shadow-2xl"
        ) do
          div(class: "py-1") { all_orgs.each { |o| org_switcher_row(o) } }
          div(class: "border-t border-voodu-border py-1") do
            button(
              type: "button",
              data: {action: "org-manager#open click->dropdown#close"},
              class: "w-full flex items-center gap-2 px-3 py-1.5 text-left text-[12px] text-voodu-muted hover:bg-voodu-surface-2 hover:text-voodu-text"
            ) do
              render Icon::BuildingOffice2Outline.new(class: "w-3.5 h-3.5 shrink-0")
              span { "Manage orgs" }
            end
          end
        end
      end

      render Components::Orgs::Overlay.new(orgs: all_orgs)
    end
  end

  # org_switcher_row — the org link plus a star that pins it as the landing
  # org after sign-in. The star is a form beside the link, not inside it.
  def org_switcher_row(org)
    selected = org.id == current_org.id

    row_class = tokens(
      "flex items-center text-[12px]",
      selected ? "bg-voodu-accent-dim text-voodu-accent-2" : "text-voodu-text hover:bg-voodu-surface-2"
    )

    div(class: row_class) do
      a(
        href: org_root_path(org_id: org.short_id, server_key: nil),
        class: "flex-1 min-w-0 flex items-center gap-2 pl-3 py-1.5 text-left"
      ) do
        render Icon::BuildingOffice2Outline.new(class: "w-3.5 h-3.5 shrink-0")
        span(class: "truncate") { org.name }
      end

      org_pin_button(org)
    end
  end

  def org_pin_button(org)
    pinned = current_user&.pinned?(org)
    label = pinned ? "Unpin default org" : "Pin as default org after sign-in"
    icon_class = pinned ? "w-3.5 h-3.5 text-voodu-amber" : "w-3.5 h-3.5 text-voodu-muted hover:text-voodu-text"

    form(action: pin_org_path(org), method: "post", class: "shrink-0") do
      input(type: "hidden", name: "_method", value: "patch")
      input(type: "hidden", name: "authenticity_token", value: form_authenticity_token)

      button(type: "submit", title: label, aria: {label: label}, class: "px-3 py-1.5") do
        pinned ? render(Icon::StarSolid.new(class: icon_class)) : render(Icon::StarOutline.new(class: icon_class))
      end
    end
  end

  def server_switcher
    div(class: "relative", data: {controller: "dropdown"}) do
      button(
        type: "button",
        class: "inline-flex items-center gap-1 font-voodu-mono text-[13px] font-semibold text-voodu-text hover:text-voodu-link",
        data: {action: "click->dropdown#toggle"}
      ) do
        span(class: "truncate") { @current_server.name }
        render Icon::ChevronDownOutline.new(class: "w-3 h-3 text-voodu-muted")
      end

      div(
        hidden: true,
        data: {dropdown_target: "menu"},
        class: "absolute left-0 top-full mt-1 min-w-[240px] z-40 border border-voodu-border bg-voodu-surface shadow-2xl"
      ) do
        div(class: "py-1") { @servers.each { |i| switcher_row(i) } }
        div(class: "border-t border-voodu-border py-1") do
          a(href: servers_path(server_key: nil), class: "block px-3 py-1.5 text-[12px] text-voodu-muted hover:bg-voodu-surface-2 hover:text-voodu-text") { "manage servers →" }
        end
      end
    end
  end

  # switcher_row — URL swap. Always lands on the target server's
  # Overview (server root). The old POST flow rewrote
  # session[:current_server_id] and redirected to /; now there's
  # no session state to mutate — the URL itself is the context.
  def switcher_row(server)
    selected = server.id == @current_server.id
    a(
      href: server_root_path(org_id: server.org.short_id, server_key: server.key),
      class: tokens(
        "block w-full flex items-center gap-2 px-3 py-1.5 text-left text-[12px] font-voodu-mono",
        selected ? "bg-voodu-accent-dim text-voodu-accent-2" : "text-voodu-text hover:bg-voodu-surface-2"
      )
    ) do
      render Components::UI::StatusDot.new(status: server.status)
      span(class: "truncate flex-1") { server.name }
      span(class: "text-[10.5px] text-voodu-muted") { server.host }
    end
  end

  def chip(label, value)
    span(class: "inline-flex items-center gap-1.5 px-2 py-[3px] border border-voodu-border bg-voodu-surface text-[11.5px] whitespace-nowrap") do
      span(class: "text-voodu-muted-2") { label }
      span(class: "font-voodu-mono text-voodu-text-2") { value }
    end
  end

  # region_chip — compound chip rendering when EITHER region or
  # infra is set:
  #   region only  →  "region fra1"
  #   infra only   →  "infra hetzner"
  #   both         →  "region fra1 · hetzner"
  #   neither      →  chip collapses entirely (no DOM)
  #
  # Compound form mirrors the design beta "fra1.hetzner" hint
  # without forcing the operator to pre-format it themselves.
  def region_chip
    region = @current_server.region
    region = nil if region == "—"
    infra = @current_server.infra

    return if region.nil? && infra.nil?

    label = if region && infra
      "region"
    else
      (region ? "region" : "infra")
    end
    value =
      if region && infra
        "#{region} · #{infra}"
      else
        region || infra
      end

    chip(label, value)
  end

  # The same bar, minus what needs a server.
  #
  # It used to collapse to a line of plain text, so stepping from a server onto
  # the registry threw away the org switcher and the crumb trail — the two
  # controls that are still perfectly valid there, and the ones you reach for to
  # get back. Only the server-dependent pieces (name, status, region, uptime,
  # updated) actually have nothing to say.
  def no_server_hint
    return span(class: "text-voodu-muted text-xs") { "no server selected" } if current_org.nil?

    div(class: "flex items-center gap-2 vmd:gap-2.5 min-w-0 flex-1 vmd:flex-initial") do
      div(class: "flex items-center gap-1.5 min-w-0") do
        org_switcher
        render Icon::ChevronRightOutline.new(class: "hidden vmd:inline w-2.5 h-2.5 text-voodu-muted")
        span(class: "text-voodu-muted text-[13px]") { "servers" }
      end

      span(class: "hidden vmd:inline text-voodu-muted-2 text-xs") { "no server selected" }
    end
  end

  # Full search box — visible at 1100+. Real button now: clicking
  # opens the command palette (or operator hits Cmd-K from anywhere).
  # The Cmd-K hint only shows at 1280+ (where there's room).
  def search_box
    button(
      type: "button",
      data: {command_palette_open: ""},
      class: "hidden vmd:flex items-center gap-2 px-2.5 h-8 border border-voodu-border bg-voodu-surface w-[260px] vlg:w-[320px] text-voodu-muted hover:bg-voodu-surface-2 hover:text-voodu-text-2 transition-colors",
      role: "search",
      "aria-label": "Open command palette"
    ) do
      render Icon::MagnifyingGlassOutline.new(class: "w-3.5 h-3.5 shrink-0")
      span(class: "text-[13px] flex-1 text-left") { "Search pods, logs, actions…" }
      span(class: "hidden vlg:flex items-center gap-1") do
        render Components::UI::Kbd.new { "⌘" }
        render Components::UI::Kbd.new { "K" }
      end
    end
  end

  # Icon-only search — mobile fallback. Same target as the desktop
  # search button (command palette open).
  def search_icon
    button(
      type: "button",
      data: {command_palette_open: ""},
      class: "vmd:hidden inline-flex items-center justify-center w-9 h-9 border border-voodu-border bg-voodu-surface text-voodu-text-2 hover:bg-voodu-surface-2 shrink-0",
      aria: {label: "Open command palette"}
    ) do
      render Icon::MagnifyingGlassOutline.new(class: "w-4 h-4")
    end
  end

  # updated_pill — the entire chip is now clickable and IS the
  # refresh affordance (the old "Refresh all" button is gone — too
  # easy to read as "restart all pods", which it never did).
  #
  # Click navigates to `?refresh=1` which the dashboard controller
  # turns into a cache-bypass on OverviewData. The url uses the
  # current request path so the chip works on every page that
  # honors `?refresh=1`.
  #
  # The "Ns ago" text is driven by the `updated-at` Stimulus
  # controller — ticks every 1s without server polling. The Rails
  # render only sets the initial ISO timestamp; JavaScript handles
  # the human label client-side.
  #
  # Visual:
  #   ● updated  25s ago  ⟳
  #   dot       label       icon
  #
  # The dot's color tracks freshness: green + pulse ONLY when the agent
  # is confirmed online (live data). When it's offline/unknown the data
  # is last-known/stale — the dot goes amber + static so "updated 12d
  # ago" doesn't read as fresh. Same `!= :online` signal as the stale
  # banner + the offline pod rows.
  def updated_pill
    live = @current_server&.status == :online
    dot = live ? "var(--voodu-green)" : "var(--voodu-amber)"

    # Chip-sized (px-2 py-[3px], no fixed height) so it lines up with the
    # region / uptime chips it now sits beside in the breadcrumb.
    a(
      href: refresh_href,
      data: {
        controller: "updated-at",
        action: "click->updated-at#refresh",
        updated_at_iso_value: @updated_at.iso8601
      },
      title: "Click to refresh — bypasses the snapshot cache",
      class: "inline-flex items-center gap-1.5 px-2 py-[3px] border border-voodu-border bg-voodu-surface text-[11.5px] whitespace-nowrap text-voodu-muted hover:bg-voodu-surface-2 hover:text-voodu-text shrink-0"
    ) do
      span(
        class: tokens("inline-block rounded-full", ("animate-voodu-pulse" if live)),
        style: "width: 6px; height: 6px; background: #{dot}; box-shadow: 0 0 0 3px color-mix(in srgb, #{dot} 18%, transparent);"
      )
      span(class: "text-voodu-muted-2") { "updated" }
      span(class: "font-voodu-mono text-voodu-text-2") do
        span(data: {updated_at_target: "label"}) { "now" }
        plain " ago"
      end
      span(class: "inline-flex items-center justify-center w-4 h-4 text-voodu-muted") do
        render Icon::ArrowPathOutline.new(class: "w-3 h-3")
      end
    end
  end

  # refresh_href — preserves the current request path AND existing
  # query string (status filter, etc.), only setting/replacing
  # `refresh=1`. So clicking refresh on `/pods?status=running` lands
  # on `/pods?status=running&refresh=1` — filters survive the
  # refresh, only the snapshot cache gets invalidated.
  def refresh_href
    params = request.query_parameters.merge(refresh: 1)
    "#{request.path}?#{params.to_query}"
  end
end
