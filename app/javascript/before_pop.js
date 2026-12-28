// before-pop — the event Turbo does not have: back and forward, before anybody
// acts on them. Cancel it and Turbo never hears that the history moved.
//
// Imported before Turbo, and that order is the whole trick: listeners of
// popstate run in the order they were added, and `capture` does not change it.
window.addEventListener("popstate", (event) => {
  const beforePop = new CustomEvent("before-pop", { cancelable: true, detail: { state: event.state } })

  if (!document.dispatchEvent(beforePop)) event.stopImmediatePropagation()
})
