# frozen_string_literal: true

# A link to the GitHub settings page of a connected account.
#
# That page is one per account, so with several accounts the button opens a
# menu of them. One button that went to the first account would offer to
# uninstall an account the operator did not name.
class Components::Deploys::AccountLinks < Components::Base
  def initialize(integrations:, label:, icon:, title:, danger: false)
    @integrations = integrations
    @label = label
    @icon = icon
    @title = title
    @danger = danger
  end

  def view_template
    return single(@integrations.first) if @integrations.one?

    div(class: "relative", data: {controller: "dropdown"}) do
      trigger
      menu
    end
  end

  private

  def single(integration)
    render Components::UI::Button.new(
      tag: :a, href: integration.settings_url, target: "_blank", rel: "noopener",
      variant: :ghost, size: :sm, title: @title, class: tone
    ) { face }
  end

  def trigger
    render Components::UI::Button.new(
      type: "button", variant: :ghost, size: :sm, title: @title, class: tone,
      data: {action: "click->dropdown#toggle"}
    ) do
      face
      render Icon::ChevronDownOutline.new(class: "w-2.5 h-2.5")
    end
  end

  def menu
    div(
      hidden: true,
      data: {dropdown_target: "menu"},
      class: "absolute left-0 top-[calc(100%+4px)] z-30 min-w-[200px] max-w-[280px] max-h-[320px] " \
             "overflow-auto scrollbar-hidden border border-voodu-border-2 bg-voodu-surface shadow-2xl"
    ) do
      @integrations.each { |integration| account(integration) }
    end
  end

  def account(integration)
    a(
      href: integration.settings_url, target: "_blank", rel: "noopener",
      class: "flex items-center gap-2.5 px-3 py-2 min-h-[38px] no-underline " \
             "text-[12.5px] text-voodu-text hover:bg-voodu-hover"
    ) do
      span(class: "flex-1 min-w-0 truncate") do
        integration.account_login.presence || "Installation #{integration.installation_id}"
      end

      render Icon::ArrowTopRightOnSquareOutline.new(class: "w-3 h-3 shrink-0 text-voodu-muted")
    end
  end

  def face
    render @icon.new(class: "w-3.5 h-3.5")
    span(class: "hidden vmd:inline") { @label }
  end

  def tone = @danger ? "text-voodu-red hover:text-voodu-red" : nil
end
