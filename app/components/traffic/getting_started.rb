# frozen_string_literal: true

# Components::Traffic::GettingStarted — no server ever recorded a request. The
# step to turn it on is in the notices above; this says what will be here.
class Components::Traffic::GettingStarted < Components::Base
  def view_template
    render Components::UI::Card.new(content_class: "px-4 py-14 flex flex-col items-center gap-2 text-center") do
      render Icon::GlobeAltOutline.new(class: "w-7 h-7 text-voodu-muted")
      h2(class: "m-0 text-[15px] font-semibold text-voodu-text") { "No traffic recorded yet" }
      p(class: "m-0 max-w-[52ch] text-[13px] leading-relaxed text-voodu-muted") do
        "This screen shows who visits the hosts on your servers: countries, paths, browsers and errors. " \
          "It fills by itself once a server records its traffic."
      end
    end
  end
end
