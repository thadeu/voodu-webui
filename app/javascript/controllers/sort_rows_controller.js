import { Controller } from "@hotwired/stimulus"
import Sortable from "sortablejs"

// Rows of a form that somebody puts in order, by dragging the handle of a row
// or with the arrow keys on it. The order of the HTML is the order that is
// sent, so there is no position to keep.
//
//   <div data-controller="sort-rows">
//     <div><button type="button" data-sort-rows-handle
//                  data-action="keydown->sort-rows#key">…</button> …</div>
//   </div>
export default class extends Controller {
  connect() {
    this.sortable = new Sortable(this.element, {
      animation: 150,
      handle: "[data-sort-rows-handle]",
      ghostClass: "opacity-30",
      forceFallback: true,
      onEnd: ({ oldIndex, newIndex }) => {
        if (oldIndex !== newIndex) this.changed()
      }
    })
  }

  disconnect() {
    this.sortable.destroy()
  }

  key(event) {
    if (event.key !== "ArrowUp" && event.key !== "ArrowDown") return

    event.preventDefault()

    const handle = event.currentTarget
    const row = [...this.element.children].find((child) => child.contains(handle))
    const up = event.key === "ArrowUp"
    const other = up ? row.previousElementSibling : row.nextElementSibling

    if (!other) return

    if (up) other.before(row)
    else other.after(row)

    handle.focus()
    this.changed()
  }

  // Nothing was typed, so the form would not know that it has something to save.
  changed() {
    this.element.dispatchEvent(new Event("change", { bubbles: true }))
  }
}
