# frozen_string_literal: true

# Components::Waf::SaveBar — the foot of a rule form. It stays in sight while
# the form scrolls, with the main button always in the same corner. Not on a phone: stacked, the
# buttons would cover a quarter of the screen.
#
# The buttons come in the order of the HTML from the right: Enter presses the
# first one, and that has to be the safe one, not "block now".
class Components::Waf::SaveBar < Components::Base
  LAYOUT = "vmd:sticky vmd:bottom-0 vmd:z-10 -mx-3.5 -mb-3.5 vmd:-mx-5 vmd:-mb-5 px-3.5 vmd:px-5 py-3 " \
           "flex flex-col vmd:flex-row-reverse vmd:items-center gap-2 border-t border-voodu-border bg-voodu-surface"

  CANCEL = "inline-flex items-center justify-center h-10 vmd:h-9 px-4 text-sm font-medium border border-voodu-border " \
           "text-voodu-text-2 no-underline hover:bg-voodu-surface-2 hover:text-voodu-text"

  def view_template
    div(class: LAYOUT) do
      yield

      a(href: waf_path, class: CANCEL) { "Cancel" }
      span(class: "hidden vmd:mr-auto text-[12px] text-voodu-amber group-data-[dirty=true]/rule:inline") { "Unsaved changes" }
    end
  end
end
