# frozen_string_literal: true

# Components::Waf::EditHint — says that the name of a rule opens it. Goes inside
# the link, which is `group/edit`.
class Components::Waf::EditHint < Components::Base
  def view_template
    span(class: "inline-flex items-center gap-1 shrink-0 text-[12px] font-normal text-voodu-link group-hover/edit:underline") do
      render Icon::PencilSquareOutline.new(class: "w-3.5 h-3.5", "aria-hidden": "true")
      plain "Edit"
    end
  end
end
