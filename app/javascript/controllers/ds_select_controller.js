import { Controller } from "@hotwired/stimulus"

// ds-select — a DS-styled single-select dropdown backed by a hidden input,
// replacing a native <select>. Pairs with the `dropdown` controller on the
// same element (open/close + optional type-to-filter). Picking a row sets the
// hidden input's value + the trigger label + the active ✓, and dispatches a
// native `change` on the input so anything wired to `change->…` still fires.
export default class extends Controller {
  static targets = ["input", "label", "option"]

  connect() {
    this.initial = this.inputTarget.value
    this.form = this.element.closest("form")
    this.restore = () => this.show(this.optionTargets.find((o) => o.dataset.value === this.initial))

    this.form?.addEventListener("reset", this.restore)
  }

  disconnect() {
    this.form?.removeEventListener("reset", this.restore)
  }

  pick(event) {
    this.show(event.currentTarget)

    this.inputTarget.dispatchEvent(new Event("change", { bubbles: true }))
  }

  // A form reset does not touch a hidden input, so it comes through here too.
  show(row) {
    if (!row) return

    this.inputTarget.value = row.dataset.value
    if (this.hasLabelTarget) this.labelTarget.textContent = row.dataset.label

    this.optionTargets.forEach((o) => { o.dataset.active = String(o === row) })
  }
}
