import { Controller } from "@hotwired/stimulus"

import { enclosed, looksTyped, writeTerm, writeTyped } from "../lib/log_terms"

// Every change draws the table again, this bar included. Who was using the
// keyboard goes on typing in the new one.
let refocus = false

// The filter bar of a table: pick a field, a condition and a value, and it
// becomes a tag. The tags are the state; the search is what they say, joined.
export default class extends Controller {
  static targets = ["query", "bar", "tag", "draft", "input", "menu", "title", "options", "option"]
  static values = { fields: Array, conditions: Object, valuesUrl: String }

  connect() {
    this.draft = {}

    if (refocus) this.inputTarget.focus()

    this.quiet = refocus
    refocus = false

    if (this.quiet) this.hide()
  }

  disconnect() {
    clearTimeout(this.timer)
    this.asked?.abort()
  }

  // ── Opening ──

  focus(event) {
    if (event.target.closest("a, button")) return

    this.inputTarget.focus()
    this.open()
  }

  open() {
    this.offer()
  }

  close() {
    if (this.replacing) this.cancel()

    this.hide()
  }

  // Leaves the tag that was being changed as it was.
  cancel() {
    if (this.replacing) this.replacing.hidden = false

    this.replacing = null
    this.draft = {}
    this.draftTarget.hidden = true
    this.inputTarget.placeholder = this.hint()
    this.inputTarget.value = ""
  }

  hide() {
    this.menuTarget.hidden = true
    this.inputTarget.setAttribute("aria-expanded", "false")
  }

  // ── Steps: field, condition, value ──

  get field() {
    return this.fieldsValue.find((field) => field.name === this.draft.field)
  }

  typed() {
    const named = this.inputTarget.value.match(/^([-!]?)(\w+):$/)
    const field = !this.draft.field && named && this.fieldsValue.find(({ name }) => name === named[2].toLowerCase())

    if (field) {
      const wanted = named[1] ? ["is_not", "not_contains"] : ["is", "contains"]

      return this.step({ field: field.name, condition: wanted.find((name) => field.conditions.includes(name)) })
    }

    this.offer()
  }

  step(draft) {
    this.draft = draft
    this.inputTarget.value = ""

    const words = [this.field?.label, this.conditionsValue[draft.condition]].filter(Boolean)

    this.draftTarget.textContent = words.join(" ")
    this.draftTarget.hidden = words.length === 0
    this.inputTarget.placeholder = this.hint()
    this.inputTarget.focus()
    this.offer()
  }

  hint() {
    if (this.draft.condition) return "Value"
    if (this.draft.field) return "Condition"

    return "Add a filter"
  }

  offer() {
    clearTimeout(this.timer)
    this.asked?.abort()
    this.waiting = this.entered = false

    const text = this.inputTarget.value.trim()

    if (!this.draft.field) return this.offerFields(text)
    if (!this.draft.condition) return this.offerConditions(text)

    this.offerValues(text)
  }

  offerFields(text) {
    const wanted = text.toLowerCase()

    const fields = this.fieldsValue
      .filter(({ name, label }) => name.includes(wanted) || label.toLowerCase().includes(wanted))
      .map((field) => ({ label: field.label, note: field.hint, pick: () => this.step({ field: field.name }) }))

    if (looksTyped(text, this.fieldsValue.map(({ name }) => name))) {
      return this.show("Search", [{ label: text, note: "Enter", pick: () => this.add(enclosed(text)) }])
    }

    if (text) fields.push({ label: `Any text contains "${text}"`, pick: () => this.add(writeTerm({ condition: "contains", values: [text] })) })

    this.show("Filter by", fields)
  }

  offerConditions(text) {
    const conditions = this.field.conditions
      .map((name) => ({ label: this.conditionsValue[name], pick: () => this.step({ ...this.draft, condition: name }) }))
      .filter(({ label }) => label.includes(text.toLowerCase()))

    // Straight to the value: "Status", then "404".
    if (text && !conditions.length) {
      this.draft.condition = this.field.conditions[0]

      return this.offerValues(text)
    }

    this.show(this.field.label, conditions)
  }

  // What was typed comes first, so Enter does the same thing before and after the
  // values arrive. A country or a rule has to exist: there only the list counts.
  offerValues(text) {
    const known = this.field.named && !this.signed(text)
    const own = text && !known ? [{ label: text, note: "Enter", pick: () => this.finishTyped(text) }] : []
    const title = `${this.field.label} ${this.conditionsValue[this.draft.condition]}`

    if (!this.field.suggests || !this.draft.condition.startsWith("is")) {
      return this.show(text ? title : `${title}: type a value`, own)
    }

    if (known) this.waiting = true
    if (this.menuTarget.hidden || !this.optionsTarget.childElementCount || text) this.show(title, own)

    this.timer = setTimeout(() => this.ask(text, title, own), text ? 150 : 0)
  }

  async ask(text, title, own) {
    this.asked = new AbortController()

    const url = new URL(this.valuesUrlValue, location.href)

    url.searchParams.set("field", this.draft.field)
    url.searchParams.set("log_value", text)
    url.searchParams.set("log_query", this.others().join(" "))

    try {
      const answer = await fetch(url, { signal: this.asked.signal, headers: { Accept: "application/json" } })
      const values = answer.ok ? await answer.json() : []
      const typed = text.toLowerCase()
      const same = ({ value, label }) => [value, label].some((name) => name.toLowerCase() === typed)
      const option = ({ value, label, count }) => ({ label, note: count, pick: () => this.finish(value) })
      const exact = values.filter(same).map(option)
      const others = values.filter((value) => !same(value)).map(option)
      const offered = [...(exact.length ? exact : own), ...others]

      this.answered(offered.length ? title : `${title}: ${text ? "nothing matches" : "type a value"}`, offered)
    } catch (error) {
      if (error.name !== "AbortError") this.answered(title, own)
    }
  }

  // Enter pressed before the list was there takes its first line now.
  answered(title, options) {
    const entered = this.entered

    this.waiting = this.entered = false
    this.show(title, options)

    if (entered) this.pickMarked()
  }

  signed(text) {
    return writeTyped({ ...this.draft, text }) !== null
  }

  // ── The menu ──

  show(title, options) {
    this.offered = options
    this.titleTarget.textContent = title

    this.optionsTarget.replaceChildren(...options.map((option, index) => {
      const row = this.optionTarget.content.firstElementChild.cloneNode(true)

      row.id = `log-filter-option-${index}`
      row.querySelector("[data-part=label]").textContent = option.label
      row.querySelector("[data-part=note]").textContent = option.note ?? ""
      row.addEventListener("pointermove", () => this.mark(index))

      // Before the box loses its focus, which would close the menu.
      row.addEventListener("mousedown", (event) => event.preventDefault())
      row.addEventListener("click", () => option.pick())

      return row
    }))

    this.menuTarget.hidden = false
    this.inputTarget.setAttribute("aria-expanded", "true")
    this.mark(0)
  }

  mark(index) {
    this.marked = index

    Array.from(this.optionsTarget.children).forEach((row, at) => row.setAttribute("aria-selected", at === index))

    const row = this.optionsTarget.children[index]

    row ? this.inputTarget.setAttribute("aria-activedescendant", row.id) : this.inputTarget.removeAttribute("aria-activedescendant")
  }

  move(by) {
    if (this.menuTarget.hidden) return this.offer()
    if (!this.offered.length) return

    this.mark((this.marked + by + this.offered.length) % this.offered.length)
    this.optionsTarget.children[this.marked].scrollIntoView({ block: "nearest" })
  }

  key(event) {
    if (event.isComposing) return

    const { value } = this.inputTarget

    const act = {
      ArrowDown: () => this.move(1),
      ArrowUp: () => this.move(-1),
      Enter: () => this.pickMarked(),
      Tab: value && !this.menuTarget.hidden ? () => this.pickMarked() : null,
      Escape: () => this.escape(),
      Backspace: value === "" ? () => this.back() : null,
    }[event.key]

    if (!act) return

    event.preventDefault()
    act()
  }

  escape() {
    if (this.draft.field || this.replacing) return this.cancel() || this.offer()

    this.hide()
  }

  pickMarked() {
    if (this.menuTarget.hidden) return this.offer()

    if (this.waiting) {
      this.entered = true

      return
    }

    this.offered[this.marked]?.pick()
  }

  // One step back, and then the last tag.
  back() {
    if (this.replacing && !this.draft.field) return this.cancel()
    if (this.draft.condition) return this.step({ field: this.draft.field })
    if (this.draft.field) return this.step({})

    const tags = this.tagTargets

    if (tags.length) this.search(tags.slice(0, -1).map((tag) => tag.dataset.text))
  }

  // ── Tags ──

  edit(event) {
    const tag = event.currentTarget.closest("[data-log-filter-target=tag]")
    const { field, condition, text, values } = tag.dataset

    this.cancel()
    this.replacing = tag
    tag.hidden = true

    if (!field) {
      this.step({})
      this.inputTarget.value = text
      this.offer()

      return
    }

    const [value, ...more] = JSON.parse(values)

    this.step({ field, condition })

    if (more.length || !condition) return

    this.inputTarget.value = value
    this.inputTarget.select()
  }

  // `>=500`, `/.git*`, `(403 OR 429)`: a value with signs says its own condition.
  finishTyped(text) {
    const { field, condition } = this.draft
    const written = condition.startsWith("is") && writeTyped({ field, condition, text })

    written ? this.add(written) : this.finish(text)
  }

  // Two values of one field are one or the other: together they find nothing.
  finish(value) {
    const { field, condition } = this.draft

    const same = condition === "is" && this.tagTargets.find((tag) => (
      tag !== this.replacing && tag.dataset.field === field && tag.dataset.condition === "is"
    ))

    if (!same) return this.add(writeTerm({ field, condition, values: [value] }))

    const values = [...new Set([...JSON.parse(same.dataset.values), value])]

    this.search(this.texts((tag) => (tag === same ? writeTerm({ field, condition, values }) : tag.dataset.text)))
  }

  add(text) {
    if (!this.replacing) return this.search([...this.texts(), text])

    this.search(this.tagTargets.map((tag) => (tag === this.replacing ? text : tag.dataset.text)))
  }

  texts(write = (tag) => tag.dataset.text) {
    return this.tagTargets.filter((tag) => tag !== this.replacing).map(write)
  }

  // For the values of a field, every filter but the ones on that field.
  others() {
    return this.tagTargets
      .filter((tag) => tag !== this.replacing && tag.dataset.field !== this.draft.field)
      .map((tag) => tag.dataset.text)
  }

  search(terms) {
    this.queryTarget.value = terms.join(" ")
    this.hide()

    // On a phone it would only bring the keyboard back over the results.
    refocus = matchMedia("(hover: hover)").matches

    this.sending = true
    this.element.requestSubmit()
  }

  // The button is for who has no script: here a submit always comes from search.
  submit(event) {
    if (!this.sending) event.preventDefault()

    this.sending = false
  }
}
