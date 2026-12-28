import { Controller } from "@hotwired/stimulus"

// dirty-form — asks before somebody leaves a form with changes that were not
// saved. Sits on the <form>, with Components::UI::UnsavedChanges inside it.
//
// There are three ways out of a page, and each one is stopped in its own way:
//
//   a Turbo visit     turbo:before-visit can be cancelled;
//   back and forward  before-pop (before_pop.js) keeps it from Turbo, and the
//                     history goes back to this page;
//   reload and close  only the browser may ask, with its own words.
//
// data-dirty on the form says if there is something to save, for the CSS.
export default class extends Controller {
  static targets = ["template"]

  // changed: the page came back with values that were refused. They are not
  // saved, and there is no older value here to compare them with.
  static values = { changed: Boolean }

  connect() {
    this.saved = this.serialize()
    this.leaving = false
    this.track()
  }

  disconnect() {
    this.closeDialog()
  }

  track() {
    this.dirty = this.changedValue || this.serialize() !== this.saved
    this.element.dataset.dirty = String(this.dirty)

    // Read now: when before-pop comes, the history is already on the other page.
    this.historyIndex = history.state?.turbo?.restorationIndex
  }

  // ── The ways out ──

  beforeVisit(event) {
    if (!this.holds) return

    event.preventDefault()

    const { url } = event.detail

    this.ask(() => window.Turbo.visit(url))
  }

  beforePop(event) {
    if (this.returning) {
      this.returning = false
      event.preventDefault()

      return
    }

    const steps = event.detail.state?.turbo?.restorationIndex - this.historyIndex

    if (!this.holds || !steps) return

    event.preventDefault()

    this.returning = true
    history.go(-steps)
    this.ask(() => history.go(steps))
  }

  beforeUnload(event) {
    if (this.holds) event.preventDefault()
  }

  // ── A save on its way is a visit too, and must pass ──

  // The same goes for a form elsewhere on the page marked data-discards-changes
  // (deleting what is being edited). A submit into a frame leaves nothing.
  submitStart({ target, detail }) {
    const own = target === this.element && !detail.formSubmission.submitter?.dataset.turboFrame

    if (own || "discardsChanges" in target.dataset) this.leaving = true
  }

  submitEnd({ detail }) {
    if (!detail.success) this.leaving = false
  }

  // ── The answers ──

  save() {
    this.closeDialog()
    this.element.requestSubmit()
  }

  leave() {
    const go = this.go

    this.leaving = true
    this.closeDialog()

    // A cached copy would show the changes again as if they were saved.
    window.Turbo.cache.exemptPageFromCache()
    go()
  }

  stay() {
    this.closeDialog()
    this.dispatch("stay")
  }

  // ── Helpers ──

  get holds() {
    return this.dirty && !this.leaving
  }

  ask(go) {
    this.go = go

    if (this.dialog) return

    this.dialog = this.templateTarget.content.firstElementChild.cloneNode(true)
    this.element.append(this.dialog)
  }

  closeDialog() {
    this.dialog?.remove()
    this.dialog = null
  }

  serialize() {
    return new URLSearchParams(new FormData(this.element)).toString()
  }
}
