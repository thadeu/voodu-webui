# frozen_string_literal: true

class Views::Traffic::Frame < Views::Base
  def initialize(data:)
    @data = data
  end

  def view_template
    turbo_frame_tag(TrafficController::FRAME) do
      render Components::Traffic::Body.new(data: @data)
    end
  end
end
