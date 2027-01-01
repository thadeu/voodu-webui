# frozen_string_literal: true

# One block of Traffic WAF, for the frame that asked for it.
class Views::Waf::Block < Views::Base
  CONTENT = {"stats" => "Stats", "rules" => "RulesCard", "latest" => "Latest"}.freeze

  # options — what the block needs besides the data.
  def initialize(data:, name:, failed: false, **options)
    @data = data
    @name = name
    @failed = failed
    @options = options
  end

  def view_template
    turbo_frame_tag(Views::Waf::Index.frame_id(@name)) do
      @failed ? failure : render(Components::Waf.const_get(CONTENT.fetch(@name)).new(data: @data, **@options))
    end
  end

  private

  def failure
    render Components::UI::Callout.new(tone: :danger, title: "This part could not load") do
      p(class: "m-0 text-[12.5px] text-voodu-text-2") { "It tries again by itself in 30 seconds." }
    end
  end
end
