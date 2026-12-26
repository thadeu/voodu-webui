# frozen_string_literal: true

# Components::Traffic::LazyFrame — a block that asks for its own content: a
# placeholder with the final height now, the content when its request answers.
#
# `loading: lazy` so a block below the fold is only asked for when somebody
# scrolls to it. `refresh: morph` so the 30s reload touches what changed:
# without it the map is thrown away and drawn again, which reads as a blink.
class Components::Traffic::LazyFrame < Components::Base
  # height — none means that the block may well be empty, so nothing is drawn
  # before it answers.
  def initialize(id:, src:, title: nil, height: nil)
    @id = id
    @src = src
    @title = title
    @height = height
  end

  def view_template
    turbo_frame_tag(
      @id, src: @src, loading: "lazy", target: "_top", refresh: "morph", class: "block min-w-0 [&>section]:h-full"
    ) { placeholder if @height }
  end

  private

  # With its title, so a slow block already says what is coming.
  def placeholder
    div(role: "status", "aria-busy": "true", class: tokens("flex flex-col border border-voodu-border bg-voodu-surface", @height)) do
      if @title
        div(class: "px-3.5 py-2.5 border-b border-voodu-border text-[12px] font-semibold uppercase tracking-wider text-voodu-muted") { @title }
      end

      div(class: "flex-1 m-3.5 bg-voodu-surface-2 motion-safe:animate-pulse")
      span(class: "sr-only") { "Loading" }
    end
  end
end
