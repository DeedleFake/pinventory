const RESET_MS = 2000
const ANNOUNCEMENTS = {idle: "", copied: "Copied to clipboard", failed: "Copy failed"}

const ClipboardCopy = {
  mounted() {
    this.el.addEventListener("click", (e) => {
      e.preventDefault()
      this.copy(this.el.dataset.copy)
    })
  },
  async copy(value) {
    let state
    try {
      await navigator.clipboard.writeText(value)
      state = "copied"
    } catch {
      state = "failed"
    }
    if (this.el.isConnected) this.show(state)
  },
  show(state) {
    clearTimeout(this.resetTimer)
    this.el.dataset.state = state
    this.el.querySelector("[aria-live]").textContent = ANNOUNCEMENTS[state]
    if (state !== "idle") {
      this.resetTimer = setTimeout(() => this.show("idle"), RESET_MS)
    }
  },
  destroyed() {
    clearTimeout(this.resetTimer)
  },
}

export default ClipboardCopy
