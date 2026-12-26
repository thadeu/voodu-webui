import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"

// The label that follows the pointer over the world map, and the click that
// filters by a country. The country list beside the map does the same with real
// links, so nothing here is the only way to get to a number.
export default class extends Controller {
  static targets = ["tooltip", "name", "requests", "visitors"]

  show(event) {
    const { name, requests, visitors } = event.currentTarget.dataset

    this.nameTarget.textContent = name
    this.requestsTarget.textContent = requests
    this.visitorsTarget.textContent = visitors
    this.tooltipTarget.hidden = false

    this.place(event)
  }

  hide() {
    this.tooltipTarget.hidden = true
  }

  pick(event) {
    const { url, frame } = event.currentTarget.dataset

    Turbo.visit(url, { frame, action: "advance" })
  }

  // Kept inside the card: past the middle it opens to the left of the pointer.
  place(event) {
    const box = this.element.getBoundingClientRect()
    const x = event.clientX - box.left
    const y = event.clientY - box.top
    const left = x > box.width / 2 ? x - this.tooltipTarget.offsetWidth - 12 : x + 12

    this.tooltipTarget.style.left = `${Math.max(0, left)}px`
    this.tooltipTarget.style.top = `${Math.max(0, y - this.tooltipTarget.offsetHeight - 8)}px`
  }
}
