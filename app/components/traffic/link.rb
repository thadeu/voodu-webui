# frozen_string_literal: true

# Components::Traffic::Link — a click that changes the page's filters.
#
# A real anchor and not a button: the filters live in the URL, so opening one in
# a new tab, or sending it to somebody, has to work.
class Components::Traffic::Link < Components::Base
  def initialize(query:, **attrs)
    @query = query
    @attrs = attrs
  end

  def view_template(&block)
    a(
      href: traffic_path(params: @query),
      data: {turbo_frame: TrafficController::FRAME, turbo_action: "advance", **@attrs.fetch(:data, {})},
      **@attrs.except(:data), &block
    )
  end
end
