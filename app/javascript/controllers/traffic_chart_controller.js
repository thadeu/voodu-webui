import { Controller } from "@hotwired/stimulus"

const GAP = 10

// What is inside one bar of the chart. A mouse reads the bar it is over. A
// finger can slide along the bars, and the last one stays open until a second
// tap on it, or a tap anywhere else.
export default class extends Controller {
  static targets = ["plot", "bar", "tooltip", "name", "total", "row"]

  connect() {
    this.frame = this.element.closest("turbo-frame")
    this.restore = this.restore.bind(this)
    this.frame?.addEventListener("turbo:frame-render", this.restore)
  }

  disconnect() {
    this.frame?.removeEventListener("turbo:frame-render", this.restore)
  }

  press(event) {
    const bar = this.barAt(event)

    this.tapped = bar && bar.dataset.at === this.at
    this.show(bar)
  }

  move(event) {
    const bar = this.barAt(event)

    if (bar?.dataset.at === this.at) return

    this.tapped = false
    this.show(bar)
  }

  release(event) {
    if (event.pointerType !== "mouse" && this.tapped) this.clear()
  }

  // Lifting a finger also "leaves", and that one stays open.
  leave(event) {
    if (event.pointerType === "mouse") this.clear()
  }

  outside(event) {
    if (this.hasPlotTarget && !this.plotTarget.contains(event.target)) this.clear()
  }

  key(event) {
    const last = this.barTargets.length - 1
    const current = this.barTargets.findIndex((bar) => bar.dataset.at === this.at)

    const next = {
      ArrowLeft: current < 0 ? last : Math.max(0, current - 1),
      ArrowRight: current < 0 ? 0 : Math.min(last, current + 1),
      Home: 0,
      End: last,
    }[event.key]

    if (event.key === "Escape") this.clear()
    if (next === undefined) return

    event.preventDefault()
    this.show(this.barTargets[next])
  }

  clear() {
    this.show(null)
  }

  // The 30s reload puts the page back as the server wrote it, with new numbers
  // and maybe one bar further: open the same moment again, if it is still there.
  restore() {
    if (this.at) this.show(this.barTargets.find((bar) => bar.dataset.at === this.at))
  }

  show(bar) {
    this.at = bar?.dataset.at
    this.barTargets.forEach((other) => other.toggleAttribute("data-active", other === bar))

    if (!this.hasTooltipTarget) return

    this.tooltipTarget.hidden = !bar

    if (!bar) return

    this.fill(JSON.parse(bar.dataset.reading))
    this.place(bar)
  }

  fill({ name, total, parts }) {
    this.nameTarget.textContent = name
    this.totalTarget.textContent = total

    this.rowTargets.forEach((row) => {
      const part = parts[row.dataset.family]

      row.hidden = !part

      if (!part) return

      row.querySelector("[data-part=count]").textContent = part[0]
      row.querySelector("[data-part=share]").textContent = part[1]
    })
  }

  // Beside the bar, never on it. A phone has no room there, so it goes above the
  // plot, where the finger does not cover it either.
  place(bar) {
    const tip = this.tooltipTarget
    const room = this.plotTarget.offsetWidth
    const start = bar.offsetLeft
    const end = start + bar.offsetWidth

    let left = end + GAP
    let top = 0

    if (left + tip.offsetWidth > room) left = start - GAP - tip.offsetWidth

    if (left < 0) {
      left = Math.min(Math.max(0, (start + end - tip.offsetWidth) / 2), room - tip.offsetWidth)
      top = -tip.offsetHeight - GAP
    }

    tip.style.left = `${left}px`
    tip.style.top = `${top}px`
  }

  // By position and not by what is under the pointer: a finger keeps pointing at
  // the bar it first touched.
  barAt(event) {
    const box = this.plotTarget.getBoundingClientRect()
    const index = Math.floor(((event.clientX - box.left) / box.width) * this.barTargets.length)

    return this.barTargets[Math.min(Math.max(index, 0), this.barTargets.length - 1)]
  }
}
