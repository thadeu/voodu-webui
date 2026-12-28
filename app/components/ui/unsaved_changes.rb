# frozen_string_literal: true

# Components::UI::UnsavedChanges — the question somebody gets when they leave a
# form with changes that were not saved. Render it inside the form, and give the
# form `UnsavedChanges.form_data`; the dirty-form controller does the rest.
#
# Without it a switch that was only flipped looks the same as one that is in
# force, and people leave the page sure that they turned it on.
class Components::UI::UnsavedChanges < Components::Base
  ACTIONS = [
    "input->dirty-form#track",
    "change->dirty-form#track",
    "turbo:submit-start@document->dirty-form#submitStart",
    "turbo:submit-end@document->dirty-form#submitEnd",
    "turbo:before-visit@document->dirty-form#beforeVisit",
    "before-pop@document->dirty-form#beforePop",
    "beforeunload@window->dirty-form#beforeUnload"
  ].join(" ").freeze

  # changed — the form was drawn with values that were refused, so it has
  # something to lose before anybody touches it.
  # controller, action — what else the form is wired to.
  def self.form_data(changed: false, controller: nil, action: nil)
    {
      controller: ["dirty-form", controller].compact.join(" "), action: [ACTIONS, action].compact.join(" "),
      dirty_form_changed_value: changed.to_s
    }
  end

  # save — false for a form with more than one way to save: a "Save" here would
  # have to pick one, and nobody could tell which.
  def initialize(message: "You changed this page, but did not save it. If you leave now, the changes are lost.", save: true)
    @message = message
    @save = save
  end

  def view_template
    template(data: {dirty_form_target: "template"}) do
      div(data: {action: "modal:close->dirty-form#stay"}) { dialog }
    end
  end

  private

  def dialog
    modal = Components::UI::Modal.new(title: "Unsaved changes", icon: :ExclamationTriangleOutline, size: :md)
      .with_footer { answers }

    render(modal) do
      p(class: "m-0 px-4 py-4 text-[13px] leading-relaxed text-voodu-text-2") { @message }
    end
  end

  def answers
    div(class: "w-full flex flex-col vmd:flex-row vmd:justify-end gap-2") do
      answer("Keep editing", "modal#close", :secondary)
      answer("Leave without saving", "dirty-form#leave", :danger)
      answer("Save", "dirty-form#save", :primary) if @save
    end
  end

  def answer(label, action, variant)
    render(
      Components::UI::Button.new(
        variant: variant, size: :md, class: "w-full vmd:w-auto min-h-10 vmd:min-h-0", data: {action: "click->#{action}"}
      )
    ) { label }
  end
end
