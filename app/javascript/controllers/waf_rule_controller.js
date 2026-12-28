import { Controller } from "@hotwired/stimulus"

// The form of a WAF rule: rows of conditions, only the fields that fit the
// choices, and the test beside it, which is the same form sent to another URL
// and answered into its own frame.
//
// Everything it does the server checks again, and a rule saves without it.
export default class extends Controller {
  static targets = [
    "rows", "row", "template", "field", "comparison", "value", "slot", "picker", "hints",
    "action", "limit", "trial", "now", "plain", "test"
  ]

  static LABELS = {
    block: "Save and block now", slow_down: "Save and slow down now"
  }

  static WAIT = 500

  connect() {
    this.next = this.rowTargets.length
    this.refresh()
  }

  disconnect() {
    clearTimeout(this.timer)
  }

  changed(event) {
    // Typing in the filter of a list changes nothing in the rule.
    if (event?.target.matches("[data-dropdown-target='filter']")) return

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
    else this.empty(row)

    // Told as an event, so whoever else follows the form hears it too.
    this.element.dispatchEvent(new Event("change", { bubbles: true }))
  }

  refresh() {
    this.rowTargets.forEach((row) => this.fit(row))

    const action = this.actionTargets.find((radio) => radio.checked)?.value
    const harmless = action === "record" || action === "allow"

    this.limitTarget.hidden = action !== "slow_down"
    this.trialTarget.hidden = harmless
    this.nowTarget.hidden = harmless
    this.plainTarget.hidden = !harmless

    if (!harmless) this.nowTarget.textContent = this.constructor.LABELS[action]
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
    this.pick(row, field)
  }

  // The list of the chosen field in place of the text, when it has one.
  pick(row, field) {
    const slot = this.within(row, "slot")
    const value = this.within(row, "value")
    const source = this.pickerTargets.find((picker) => picker.dataset.field === field)
    const current = slot.querySelector("[data-picker]")

    value.hidden = Boolean(source)
    value.disabled = Boolean(source)

    if (current?.dataset.picker === source?.dataset.field) return

    current?.remove()

    if (source) slot.insertAdjacentHTML("beforeend", source.innerHTML.replaceAll("INDEX", value.name.match(/\d+/)[0]))
  }

  empty(row) {
    this.within(row, "value").value = ""
    row.querySelector("[data-picker]")?.remove()
  }

  within(row, name) {
    return row.querySelector(`[data-waf-rule-target='${name}']`)
  }

  get hints() {
    return JSON.parse(this.hintsTarget.dataset.hints)
  }
}
