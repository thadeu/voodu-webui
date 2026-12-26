// A <details> the reader opened stays open when a frame reloads by morphing.
//
// The server always renders it closed, so the morph would take `open` away: the
// list somebody is reading would fold by itself on the next 30 second tick.
document.addEventListener("turbo:before-morph-attribute", (event) => {
  if (event.target.tagName === "DETAILS" && event.detail.attributeName === "open") {
    event.preventDefault()
  }
})
