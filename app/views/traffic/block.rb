# frozen_string_literal: true

# One block of Traffic Analytics, for the frame that asked for it.
class Views::Traffic::Block < Views::Base
  def initialize(data:, name:, failed: false)
    @data = data
    @name = name
    @failed = failed
  end

  def view_template
    turbo_frame_tag(Components::Traffic::Block.frame_id(@name)) do
      @failed ? failure : render(Components::Traffic::Block.content(@name, @data))
    end
  end

  private

  def failure
    render Components::UI::Callout.new(tone: :danger, title: "This part could not load") do
      p(class: "m-0 text-[12.5px] text-voodu-text-2") { "It tries again by itself in 30 seconds." }
    end
  end
end
