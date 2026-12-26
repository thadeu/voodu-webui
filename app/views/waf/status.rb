# frozen_string_literal: true

class Views::Waf::Status < Views::Base
  def initialize(data:)
    @data = data
  end

  def view_template
    turbo_frame_tag(WafController::STATUS_FRAME) { render Components::Waf::Status.new(data: @data) }
  end
end
