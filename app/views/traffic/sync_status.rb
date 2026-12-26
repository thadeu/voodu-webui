# frozen_string_literal: true

# The state of each server on Traffic Configurations, for the frame that polls.
class Views::Traffic::SyncStatus < Views::Base
  def initialize(form:)
    @form = form
  end

  def view_template
    turbo_frame_tag(TrafficSettingsController::STATUS_FRAME) do
      render Components::Traffic::SyncStatus.new(form: @form)
    end
  end
end
