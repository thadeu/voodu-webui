Rails.application.routes.draw do
  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", :as => :rails_health_check

  # Sign-in, sign-out and the OAuth callback, owned by the gem's engine. The
  # mount point is the ONLY thing this file decides — everything else about the
  # flow is configured in config/initializers/clowk.rb, and `mount_path` there
  # must match the mount here: the gem builds the paths it redirects to from
  # the config, not from this table.
  #
  # Mounted at root, so the door is `/sign_in` with no prefix. The engine's
  # controllers descend from ActionController::Base and NOT from ours — a
  # sign-in route that ran the authentication chain would lock you out of
  # signing in.
  mount Clowk::Engine => "/"

  # `/login` — a friendlier name for the same door. An alias by redirect rather
  # than a second route into the controller, so there stays exactly one real
  # sign-in path and this is plainly a shortcut to it.
  #
  # 302, not the default 301: browsers cache a permanent redirect, so if the
  # engine's mount ever moves, everyone who visited /login once would keep
  # bouncing to a path that no longer exists — and we would have no way to
  # clear it from our side.
  get "login", to: redirect(status: 302) { |_path_params, request|
    ["/sign_in", request.query_string.presence].compact.join("?")
  }

  # Development only, and defined only here: signing in without a Clowk
  # instance. Not in the production route table at all — ClowkDevToken carries
  # the second lock. See app/services/clowk_dev_token.rb.
  if Rails.env.development?
    namespace :dev do
      get "sign_in", to: "sessions#create", as: :sign_in
    end
  end

  # ActionCable WebSocket endpoint.
  #
  # Required so `turbo_stream_from` subscribers in any view (currently
  # Views::Metrics::Index for live chart updates after a metrics digest
  # broadcasts) can actually establish a WebSocket connection. Without
  # this mount, Rails generates the right
  # `<turbo-cable-stream-source>` HTML but the browser hits 404 on
  # `/cable`, silently never subscribes, and broadcasts fall on the
  # floor — chart stays frozen at pageload time.
  #
  # Rails 8 + turbo-rails doesn't auto-mount cable; the default
  # `config.action_cable.mount_path = "/cable"` only declares WHERE
  # it would be served, not that it IS served. The actual hookup is
  # this routes entry.
  mount ActionCable.server => "/cable"

  # PWA — Rails 8 ships a built-in controller (Rails::PwaController) that
  # serves manifest + service worker from app/views/pwa/*. We use the
  # ERB versions so the SW can interpolate `asset_path(...)` for
  # fingerprinted bundles in production (cache busts when CSS/JS hash
  # changes) and the manifest stays a single source of truth.
  #
  # The .erb extension on app/views/pwa/service-worker.js.erb tells
  # Rails to render it through the asset pipeline; the controller
  # sets the right MIME (application/javascript). Layout adds the
  # `<link rel="manifest">` + a tiny inline registration script.
  get "manifest" => "rails/pwa#manifest", :as => :pwa_manifest
  get "service-worker" => "rails/pwa#service_worker", :as => :pwa_service_worker

  # Server registry — scoped to an ORG, like everything else that shows data.
  # A registry with no org listed every server the operator could reach across
  # every org at once, which made "which tenant am I looking at" unanswerable
  # and left the topbar with nothing to name.
  #
  # Still server-less (no :server_key): this is the bootstrapping surface —
  # "the org has no servers, how do I add one?".
  scope ":org_id", constraints: {org_id: /[a-zA-Z0-9]{8}/} do
    resources :servers, only: [:index, :new, :create, :edit, :update, :destroy]
  end

  # The org-less door. Redirects to the registry of an org this person
  # actually belongs to. Kept because plenty of places need a "somewhere that
  # renders" with no org in hand — a refused capability, the landing when there
  # are no servers yet, a bookmark from before the routes moved. `servers` is
  # seven characters and the scope above demands eight, so they cannot collide.
  get "servers", to: "servers#redirect_to_org", as: :all_servers

  # Org registry — the server/grouping layer above servers. Also SERVER-LESS
  # (an org is created from the server-registration form, before any server
  # scope exists). CRUD returns turbo_stream so the org dropdown + manager
  # list update in place, no reload. M1 puts the org's short_id in the path.
  resources :orgs, only: [:create, :update, :destroy] do
    member { patch :pin }
  end

  # Installation-wide, so it hangs off the root rather than a server: a license
  # belongs to whoever runs this container, not to one of the boxes it watches.
  # Operational settings for the whole container — not a property of any server
  # or org, which is why they sit outside the /:org_id/:server_key prefix.
  #
  # `sso` rather than `clowk`: today Clowk is the only provider, and naming the
  # route after the vendor would make it a lie the first time another one is
  # added.
  # One controller per subject, each owning its own screen and its own actions.
  #
  # No `update` anywhere on purpose: replacing a license or a set of SSO
  # credentials is a `create`. Each writes a new row and leaves the old one, and
  # that history is what answers "when did this change, and who changed it" —
  # an update that overwrote would throw away the only record of it.
  namespace :ops do
    get "license", to: "license#index"
    post "license", to: "license#create"

    get "contact", to: "contact#new"
    post "contact", to: "contact#create"

    get "sso", to: "sso#index"
    post "sso", to: "sso#create"
    delete "sso", to: "sso#destroy"

    # Buying Pro from the console — hosted service only. See
    # Ops::BillingController for why none of these grants the plan.
    post "billing/checkout", to: "billing#checkout", as: :billing_checkout
    get "billing/return", to: "billing#checkout_return", as: :billing_return
    post "billing/cancel", to: "billing#cancel", as: :billing_cancel
    post "billing/resume", to: "billing#resume", as: :billing_resume
  end

  # ContaGorda Pay's own POST. A Rack endpoint from the gem, not a controller:
  # it verifies the signature over the raw body before anything parses it, and
  # answers 401 without calling the block when it does not verify. No session,
  # no org, no CSRF token — the signature is the whole authorization, like the
  # GitHub webhook further down.
  post "billing/pay/webhook",
    to: ContaGorda::Pay::Webhook::Endpoint.new { |event| Billing::Receive.new(event).call },
    as: :pay_webhook

  # Same shape and the same reason: installation-wide, not per-server.

  # Confirming the handover after the first real sign-in — see
  # AuthMigrationsController for why it is a second step.
  resource :auth_migration, only: [:show, :create]

  # Internal-only API for the out-of-process log poller binary.
  # Deliberately OUTSIDE the `:server_key` scope — the binary is
  # global and wants every server in one shot. Auth + loopback/
  # private-IP guards live in the controller itself (see
  # Internal::PollerController).
  namespace :internal do
    get "poller/servers", to: "poller#servers", as: :poller_servers
    # Cold-start resume point for the Go binary's metrics stream. The
    # poller's per-source watermark is in-memory (lost on restart), so
    # on boot it asks for the newest ts we've already warehoused and
    # resumes `/metrics/dump?since=<that>` — backfilling any gap while
    # the WebUI/poller was offline instead of cold-starting at now-30s.
    get "poller/metrics_watermark", to: "poller#metrics_watermark", as: :poller_metrics_watermark

    # Same, for the action trail. Separate endpoint rather than one with a
    # `?type=` because the two warehouses answer independently — a poller
    # restart resumes each stream from its own boundary.
    get "poller/activity_watermark", to: "poller#activity_watermark", as: :poller_activity_watermark
    # Inbound notification from the Go binary that a digest folder
    # has been written. PollerDigestController persists the receipt
    # row + enqueues PollerDigestJob; idempotent on sync_hash.
    get "poller/traffic_watermark", to: "poller#traffic_watermark", as: :poller_traffic_watermark
    post "poller/digest", to: "poller_digest#create", as: :poller_digest
  end

  # Bare root — if any servers exist, ApplicationController redirects
  # to /<first-server-key>/; otherwise lands on /servers/new.
  # NOT :token — Authentication#reject_stray_token 400s any request carrying a
  # `token` param outside the Clowk callback, which is what stops a session
  # being established from a query string.
  get "invites/:invite_token", to: "invites#show", as: :invite

  # Who may reach an org, and which of its servers. Org-scoped but server-less.
  scope ":org_id", constraints: {org_id: /[a-zA-Z0-9]{8}/}, as: :org do
    resources :members, only: [:index, :create, :update, :destroy], controller: "org/members" do
      member do
        post :grant
        delete :revoke
      end
    end
  end

  # GitHub sends the operator back here after they authorize the App, and it
  # knows nothing about our orgs — so this route cannot name one. The signed
  # `state` carries the org, the server and the person, and is checked before
  # anything is bound. See Integration::Github::State for why that matters.
  get "integrations/github/callback", to: "integrations/github#callback",
    as: :github_integration_callback

  # GitHub's own POST. No session, no org, no CSRF token — the HMAC is the
  # whole authorization. See Integrations::GithubWebhooksController.
  post "integrations/github/webhook", to: "integrations/github_webhooks#create",
    as: :github_integration_webhook

  # The only screen a person with no org can act on — see OnboardingsController.
  resource :onboarding, only: [:new, :create]

  root "dashboard#redirect_to_default"

  get "/styleguide", to: "styleguide#index"

  # ⌘K palette feed — GLOBAL, not server-scoped. The JS controller
  # fetches this once per session (with a 30s sessionStorage TTL)
  # and uses it to render commands for every server, not just the
  # one the operator is currently viewing. Lives at the top level
  # because there's no single server_key that owns it.
  get "/command_palette.json", to: "command_palette#commands", as: :command_palette

  # Org root — /<org8>/ (no server) bounces to a server's overview within
  # the org. 8-char constraint so it never shadows /servers, /orgs, etc.
  get ":org_id", to: "dashboard#org_root", as: :org_root, constraints: {org_id: /[a-zA-Z0-9]{8}/}

  # Server-scoped routes. Every navigation surface (overview, pods,
  # logs, metrics, alerts, settings) hangs off /<key>/ so:
  #
  #   - Switching server is a URL swap, not a server-side session
  #     mutation — bookmarks and cross-tab navigation Just Work.
  #   - Two browser tabs on different servers don't fight over
  #     session[:current_server_id].
  #   - The current server is encoded in the URL itself; no
  #     out-of-band state needed.
  #
  # Container/pod names contain dots ("clowk-web.a3f9"), so we relax
  # the path constraint that would otherwise treat the trailing token
  # as a format extension.
  #
  # Server key is exactly 6 base62 chars — matches Server::KEY_*
  # constants. The constraint here prevents the route from
  # accidentally matching /servers/new etc.
  #
  # M1: the Org (short_id, 8 base62 chars) is the OUTER segment; the server
  # (server_key, 6 chars) nests under it — every per-server route becomes
  # /<org8>/<server6>/…. A single 2-segment scope (not nested blocks) keeps
  # the whole route table un-reindented. Metrics + Alerts stay per-server here
  # (M1 is pure routing plumbing); M2/M3 promote them to org-level.
  scope ":org_id/:server_key", constraints: {org_id: /[a-zA-Z0-9]{8}/, server_key: /[a-zA-Z0-9]{6}/} do
    root "dashboard#index", as: :server_root

    get "/pods", to: "pods#index", as: :pods
    get "/pods/:name", to: "pods#show", as: :pod, constraints: {name: %r{[^/]+}}
    post "/pods/:name/restart", to: "pods#restart", as: :restart_pod, constraints: {name: %r{[^/]+}}

    # Logs — multi-source viewer + per-pod viewer + two live stream
    # proxies. `/logs/stream` MUST be registered before `/logs/:name`
    # so the matcher catches the literal first — otherwise `:name`
    # would swallow `stream` and the multi-source endpoint would render
    # the show page (HTML, wrong content-type for a stream subscriber).
    get "/logs", to: "logs#index", as: :logs
    get "/logs/stream", to: "logs#stream_all", as: :logs_stream

    # Warehouse-fed log endpoint: reads from storage/logs/<server_id>/
    # NDJSON files instead of opening a `docker logs -f` SSE through the
    # controller. Accepts ?pod=<name>&since=<iso>. Returns text/plain
    # with `[pod-name] <raw line>\n` per row (compatible with
    # log_stream_controller's existing parser). Client polls this
    # endpoint every ~2s with an advancing `since` watermark.
    #
    # Trade-off vs the SSE endpoints above: ~2s of latency between
    # log emission and visible-in-tab, but ZERO additional `docker
    # logs -f` connections on the controller (the poller already
    # maintains one per server for the warehouse).
    get "/logs/warehouse_stream", to: "logs#warehouse_stream", as: :logs_warehouse_stream

    # Pods picker drawer body. MUST live BEFORE `/logs/:name` —
    # otherwise the `:name` matcher swallows "pods_picker" and the
    # operator's click on the All pods chip serves the logs viewer
    # (with name=pods_picker) instead of the multi-select drawer.
    # See same ordering note above for /logs/stream.
    get "/logs/pods_picker", to: "logs#pods_picker", as: :pods_picker_logs

    # Logs analytics — historical search over the local NDJSON warehouse
    # (LogSearchData), distinct from the live tail above. `index` is
    # dual-mode (mirrors the Turbo-Frame branch in metrics / logs#show):
    # a frame request re-renders ONLY the results table so the filter bar
    # re-queries without reloading the chrome; a full navigation renders
    # the whole page with the query applied, so a URL like
    # /logs/analytics?range=1h&q=callid is bookmarkable + shareable.
    # `surrounding` returns the Surrounding Logs modal body (bare markup,
    # fetched + injected by the log-analytics Stimulus controller).
    #
    # MUST precede `/logs/:name` for the same reason as /logs/stream —
    # the `:name` matcher would otherwise swallow "analytics".
    get "/logs/analytics", to: "logs_analytics#index", as: :logs_analytics
    get "/logs/analytics/surrounding", to: "logs_analytics#surrounding", as: :logs_analytics_surrounding
    # Synchronous export of the CURRENT query (same filters), streamed as
    # a download — `fmt` (not `format`, which Rails reserves for the
    # response Mime). Copy actions fetch the same endpoint.
    get "/logs/analytics/export", to: "logs_analytics#export", as: :logs_analytics_export

    get "/logs/:name", to: "logs#show", as: :pod_logs, constraints: {name: %r{[^/]+}}
    get "/logs/:name/stream", to: "logs#stream", as: :pod_log_stream, constraints: {name: %r{[^/]+}}

    get "/metrics", to: "metrics#index", as: :metrics
    get "/metrics/chart", to: "metrics#chart", as: :metrics_chart
    get "/metrics/display_settings", to: "metrics#display_settings", as: :metrics_display_settings

    # Rows feed for Table panels — a DataSource (DataTable::Registry) page
    # as JSON. The DataTable Stimulus controller pulls from here (filter /
    # paging / live-append cursors live in the query string).
    get "/metrics/datatable/:source/rows", to: "datatable#rows", as: :metrics_datatable_rows,
      constraints: {source: /[a-z0-9_]+/}

    # Builder "Test request" — fire an in-progress http panel config server-side
    # and return the raw response + the mapped output (the mapping preview loop).
    post "/metrics/datatable/http/test", to: "datatable#test", as: :metrics_datatable_http_test

    # Builder panel preview — render an in-progress panel (JSON in the body) as
    # its real dashboard card, so the operator sees it before saving.
    post "/metrics/previews/panel", to: "metrics#preview", as: :metrics_preview_panel

    # HEP3 call-flow ladder — drill-down off a DataTable (hep3) row. Returns
    # the overlay fragment injected by the page host (mirrors #surrounding).
    # corr_id/scope/name ride in the query string (a SIP Call-ID has @ and .).
    get "/metrics/hep3/call", to: "hep3#call", as: :metrics_hep3_call
    get "/hep3", to: "hep3#index", as: :hep3
    get "/hep3/count", to: "hep3#count", as: :hep3_count
    get "/hep3/display_settings", to: "hep3#display_settings", as: :hep3_display_settings
    # FreeSWITCH (voodu-fswapi plugin) — status, count history, live lists.
    get "/fswapi", to: "fswapi#index", as: :fswapi

    # Saved metric dashboards — named multi-panel views the operator
    # builds in the right-drawer builder. `show` is omitted: a dashboard
    # is "viewed" via /metrics?dashboard=<id> (the existing metrics page
    # renders its panels), not a standalone page. pin/unpin set the
    # single per-server default that /metrics opens to.
    resources :metric_dashboards, path: "metrics/dashboards", except: [:show] do
      member do
        post :pin
        post :unpin
      end
    end

    # Activity — the operator-action trail for this server, read from the
    # local warehouse the poller fills. Per-server and not org-level: an action
    # happens to one box, and the row names that box's config keys and resource
    # names.
    #
    # `index` is dual-mode like metrics and logs: a Turbo-Frame request
    # re-renders only the table, so a filter chip and the live tick both swap
    # rows without repainting the chrome.
    get "/activity", to: "activity#index", as: :activity

    # Traffic — who asked for what on every host of the org, from the warehouse
    # the poller fills. The page is a shell; each block of it is a frame that
    # asks for its own part.
    get "/traffic", to: "traffic#index", as: :traffic
    get "/traffic/settings", to: "traffic_settings#show", as: :traffic_settings
    patch "/traffic/settings", to: "traffic_settings#update"
    get "/traffic/settings/status", to: "traffic_settings#sync_status", as: :traffic_settings_status
    post "/traffic/settings/retry", to: "traffic_settings#retry_sync", as: :retry_traffic_settings
    post "/traffic/settings/forget", to: "traffic_settings#forget", as: :forget_traffic
    delete "/traffic/settings/data", to: "traffic_settings#clear", as: :clear_traffic

    # Traffic WAF: the rules that run on the servers before a request reaches
    # an app. The page is a shell of frames too.
    get "/traffic/waf", to: "waf#index", as: :waf
    patch "/traffic/waf", to: "waf#update"
    get "/traffic/waf/status", to: "waf#sync_status", as: :waf_status
    post "/traffic/waf/retry", to: "waf#retry_sync", as: :retry_waf
    post "/traffic/waf/turn_on", to: "waf#turn_on", as: :turn_on_waf
    patch "/traffic/waf/protections/:key", to: "waf#protection", as: :waf_protection
    get "/traffic/waf/blocks/:block", to: "waf#block", as: :waf_block,
      constraints: {block: /stats|rules|latest/}
    get "/traffic/waf/rules/values", to: "waf#rule_values", as: :waf_rule_values

    resources :waf_rules, path: "traffic/waf/rules", only: [:new, :create, :edit, :update, :destroy] do
      member do
        patch :toggle
        patch :enforce
        patch :try_out
        patch :move
      end
      # PATCH too: the form of a saved rule carries _method=patch.
      match :test, on: :collection, via: [:post, :patch]
    end

    get "/traffic/logs/values", to: "traffic#log_values", as: :traffic_log_values

    get "/traffic/blocks/:block", to: "traffic#block", as: :traffic_block,
      constraints: {block: /#{%w[notices filters kpis responses waf_logs places hosts path ip browser os device].join("|")}/}

    get "/alerts", to: "alerts#index", as: :alerts

    # Alert rules — operator-defined thresholds over the metrics
    # warehouse (CRUD + pause/resume). `show` is omitted: a rule is
    # "viewed" on /alerts itself. `defaults` seeds the host-level
    # starter pack (disk/cpu/mem) for a zero-rules server.
    resources :alert_rules, path: "alerts/rules", only: [:new, :create, :edit, :update, :destroy] do
      member { post :toggle }
      collection { post :defaults }
    end

    # Alert destinations — shared notification targets (Slack / generic
    # webhook). `test` sends a one-off probe payload. `show` omitted:
    # destinations are viewed on the /alerts Destinations tab.
    resources :alert_destinations, path: "alerts/destinations", only: [:new, :create, :edit, :update, :destroy] do
      member { post :test }
    end
    # Plugins — per server, because a plugin is installed on a controller
    # rather than owned by the org. Nothing about them is persisted here: the
    # list is the box's answer, cached briefly so a page refresh does not
    # reach across the network for something that changes rarely.
    #
    # `index` is dual-mode like metrics and logs: a Turbo-Frame request
    # re-renders only the grid, so an install that is still running resolves
    # itself without the operator reloading.
    get "/plugins", to: "plugins#index", as: :plugins
    post "/plugins", to: "plugins#create", as: :install_plugin
    delete "/plugins/:name", to: "plugins#destroy", as: :plugin, constraints: {name: %r{[^/]+}}

    # Environment variables of one pod, edited in a drawer on the pod page.
    #
    # Nested under the pod because the pod IS the bucket: `runa-pg.0` resolves
    # to scope `runa`, resource `pg`. Asking the operator to name that again on
    # a screen of its own was what the removed /config page did.
    #
    # `new` and `edit` are GETs that render the drawer body; `reveal` is the
    # separate request that puts a value on screen only once somebody asks.
    get "/pods/:pod_name/env/new", to: "pod_env#new", as: :new_pod_env,
      constraints: {pod_name: %r{[^/]+}}
    get "/pods/:pod_name/env/edit", to: "pod_env#edit", as: :edit_pod_env,
      constraints: {pod_name: %r{[^/]+}}
    get "/pods/:pod_name/env/reveal", to: "pod_env#reveal", as: :reveal_pod_env,
      constraints: {pod_name: %r{[^/]+}}
    post "/pods/:pod_name/env", to: "pod_env#create", as: :pod_env,
      constraints: {pod_name: %r{[^/]+}}
    delete "/pods/:pod_name/env", to: "pod_env#destroy",
      constraints: {pod_name: %r{[^/]+}}

    # VooduCD — the repositories that deploy to THIS server.
    #
    # `?repo=owner/name` opens one card rather than a nested route: the
    # repository name carries a slash, and a path segment holding one is a
    # constraint every link has to remember. A query parameter also keeps the
    # opened card bookmarkable, which a drawer would not.
    #
    # Read-only, and there is no create/update/destroy below on purpose. The
    # integration is passive — the App has no `contents: write` — so the way to
    # change a trigger is to commit to the repository, where the change is
    # reviewable. See Views::Deploys::Index, which says so on the screen
    # instead of leaving somebody hunting for a save button.
    # ONE SCREEN, two tabs. The tab is a path segment because it swaps the
    # whole content — it is a place, not a filter — while what is selected
    # INSIDE a tab stays in the query.
    #
    # `/deployments` used to be its own screen with its own sidebar entry. It
    # was two entries for one question: "did my push land" starts at a
    # repository and ends at a deployment, and making that a navigation problem
    # was the reason to fold them together.
    get "/deploys", to: redirect { |p, _| "/#{p[:org_id]}/#{p[:server_key]}/deploys/repositories" }

    get "/deploys/repositories", to: "deploys#repositories", as: :deploys_repositories
    get "/deploys/deployments", to: "deploys#deployments", as: :deploys_deployments
    get "/deploys/deployments/:id", to: "deploys#deployment", as: :deploys_deployment

    # The play button. A push a trigger file marked `deploy: manual` held back
    # is released from here — this commit, chosen by a person, and not the
    # newest one because it was newest.
    post "/deploys/deployments/:id/dispatch", to: "deploys#dispatch_deployment", as: :dispatch_deploys_deployment

    # Every delivery that arrived, and what became of it. The tab an operator
    # opens when the other two disagree with what they expected.
    get "/deploys/webhooks", to: "deploys#webhooks", as: :deploys_webhooks
    get "/deploys/webhooks/:id", to: "deploys#webhook", as: :deploys_webhook
    post "/deploys/refresh", to: "deploys#refresh", as: :refresh_deploys

    # Pointing a repository at this server, and taking it back. These are the
    # only WRITES in VooduCD, and they write two places — the box's trigger and
    # our listing. See DeploysController#connect_repo for why the order differs
    # between the two directions.
    post "/deploys/connect", to: "deploys#connect_repo", as: :connect_repo_deploys
    delete "/deploys/connect", to: "deploys#disconnect_repo", as: :disconnect_repo_deploys

    # A GET because it answers rather than changes: the box reads its own
    # config and asks GitHub a question. It lands in a Turbo frame, so the
    # operator keeps the card they were reading.
    get "/deploys/preflight", to: "deploys#preflight", as: :preflight_deploys

    # Connecting this server's deploys to a source provider.
    #
    # Server-scoped because "which server deploys from GitHub" is a per-server
    # decision — the installation itself is per GitHub account, since GitHub
    # allows one per App, but the choice of which box uses it is made while
    # looking at that box.
    get "/integrations/github/connect", to: "integrations/github#connect", as: :connect_github

    get "/settings", to: "settings#index", as: :settings
    # Settings actions stay under the same server scope so the
    # per-server context (current_server) flows through naturally.
    post "/settings/reconnect", to: "settings#reconnect", as: :reconnect_settings
    post "/settings/prune_images", to: "settings#prune_images", as: :prune_images_settings
    delete "/settings/pats/:pat_id", to: "settings#revoke_pat", as: :revoke_pat_settings
  end
end
