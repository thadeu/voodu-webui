import { Controller } from "@hotwired/stimulus"

// The form of a WAF rule: rows of conditions, only the fields that fit the
// choices, and the test beside it, which is the same form sent to another URL
// and answered into its own frame.
//
// Everything it does the server checks again, and a rule saves without it.
export default class extends Controller {
  static targets = [
    "rows", "row", "template", "field", "comparison", "value", "hints",
    "action", "limit", "trial", "now", "test"
  ]

  static LABELS = {
    block: "Save and block now", slow_down: "Save and slow down now", record: "Save", allow: "Save"
  }

  static WAIT = 500

  connect() {
    this.next = this.rowTargets.length
    this.refresh()
  }

  disconnect() {
    clearTimeout(this.timer)
  }

  changed() {
    this.refresh()

    clearTimeout(this.timer)
    this.timer = setTimeout(() => this.element.requestSubmit(this.testTarget), this.constructor.WAIT)
  }

  add() {
    this.rowsTarget.insertAdjacentHTML("beforeend", this.templateTarget.innerHTML.replaceAll("INDEX", this.next++))
    this.refresh()
    this.valueTargets.at(-1).focus()
  }

  // The last row is emptied and not removed: a form with nowhere to type is a
  // dead end.
  remove({ currentTarget }) {
    const row = currentTarget.closest("[data-waf-rule-target='row']")

    if (this.rowTargets.length > 1) row.remove()
    else this.within(row, "value").value = ""

    this.changed()
  }

  refresh() {
    this.rowTargets.forEach((row) => this.fit(row))

    const action = this.actionTargets.find((radio) => radio.checked)?.value
    const harmless = action === "record" || action === "allow"

    this.limitTarget.hidden = action !== "slow_down"
    this.trialTarget.hidden = harmless
    this.trialTarget.disabled = harmless
    this.nowTarget.textContent = this.constructor.LABELS[action]
  }

  fit(row) {
    const field = this.within(row, "field").value
    const value = this.within(row, "value")

    row.querySelectorAll("[data-waf-rule-target='comparison']").forEach((set) => {
      const active = set.dataset.fields.split(" ").includes(field)

      set.hidden = !active
      set.disabled = !active
    })

    value.placeholder = this.hints[field]
    value.setAttribute("list", `waf-${field}`)
  }

  within(row, name) {
    return row.querySelector(`[data-waf-rule-target='${name}']`)
  }

  get hints() {
    return JSON.parse(this.hintsTarget.dataset.hints)
  }
}
