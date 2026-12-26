import { Controller } from "@hotwired/stimulus"

// Reads the bar under the pointer (or the finger) out in the header of the card.
export default class extends Controller {
  static targets = ["readout"]

  show(event) {
    const column = event.target.closest("[data-readout]")

    this.readoutTarget.textContent = column?.dataset.readout ?? ""
  }

  clear() {
    this.readoutTarget.textContent = ""
  }
}
