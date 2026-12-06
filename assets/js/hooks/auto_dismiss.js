// Closes a flash on its own after data-dismiss-after milliseconds. The
// countdown pauses while the pointer is over the flash, so it can be read.
//
// Usage: <div id="..." phx-hook="AutoDismiss" phx-click={...} data-dismiss-after="8000">
//
// It closes the flash by clicking it, which runs the flash's phx-click
// (clear it on the server, then hide it), just like the close button.

const AutoDismiss = {
  mounted() {
    this.remaining = Number(this.el.dataset.dismissAfter)
    this.el.addEventListener("mouseenter", () => this.pause())
    this.el.addEventListener("mouseleave", () => this.resume())
    this.resume()
  },

  destroyed() {
    clearTimeout(this.timer)
  },

  resume() {
    this.startedAt = Date.now()
    this.timer = setTimeout(() => this.el.click(), this.remaining)
  },

  pause() {
    clearTimeout(this.timer)
    this.remaining -= Date.now() - this.startedAt
  },
}

export default AutoDismiss
