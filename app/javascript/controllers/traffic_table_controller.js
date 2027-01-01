import { Controller } from "@hotwired/stimulus"

const PAGE = "traffic"

// A table (the WAF Logs, the rules of the WAF) loads in a frame of its own, so
// its search and order never reach the address of the page by themselves: a
// reload, or a click on another range, would lose them. This copies them there,
// and gives them to every request that draws the page again.
export default class extends Controller {
  static targets = ["search"]

  // state: what travels, and the value that is not worth writing (see
  // TableState#query).
  static values = {
    frame: { type: String, default: "traffic-waf_logs" },
    state: { type: Object, default: { log_query: "", sort: "-time", rows: "10" } },
  }

  connect() {
    this.keep = this.keep.bind(this)
    this.carry = this.carry.bind(this)

    this.element.addEventListener("turbo:frame-load", this.keep)
    this.element.addEventListener("turbo:before-fetch-request", this.carry)
  }

  disconnect() {
    this.release()
    this.element.removeEventListener("turbo:frame-load", this.keep)
    this.element.removeEventListener("turbo:before-fetch-request", this.carry)
  }

  keep({ target }) {
    if (target.id !== this.frameValue) return

    const page = new URL(location.href)

    this.copy(new URL(target.src).searchParams, page.searchParams)

    if (page.href !== location.href) history.replaceState(history.state, "", page)
  }

  carry({ detail }) {
    if (detail.fetchOptions.headers["Turbo-Frame"] !== PAGE) return

    this.copy(new URL(location.href).searchParams, detail.url.searchParams)
  }

  copy(from, to) {
    Object.entries(this.stateValue).forEach(([name, usual]) => {
      const value = from.get(name) || usual

      value === usual ? to.delete(name) : to.set(name, value)
    })
  }

  // The 30s reload would wipe what somebody is typing.
  hold() {
    if (this.held) return

    this.held = true
    window.dispatchEvent(new CustomEvent("polling:pause"))
  }

  release() {
    if (!this.held) return

    this.held = false
    window.dispatchEvent(new CustomEvent("polling:resume"))
  }

  // Taken away by its own answer, the box never says that it lost the focus.
  searchTargetDisconnected() {
    this.release()
  }
}
