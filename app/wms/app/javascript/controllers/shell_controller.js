import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["toggle", "theme"]

  connect() {
    this.desktop = matchMedia("(min-width: 64rem)")
    this.reset = () => this.expand(this.desktop.matches)
    this.desktop.addEventListener("change", this.reset)
    this.reset()
    let dark = false
    try { dark = localStorage.getItem("wms-theme") === "wms-dark" } catch {}
    this.applyTheme(dark)
  }

  disconnect() {
    this.desktop.removeEventListener("change", this.reset)
  }

  expand(open) {
    this.element.classList.toggle("expanded", open)
    this.toggleTarget.setAttribute("aria-expanded", open)
  }

  toggle() {
    this.expand(!this.element.classList.contains("expanded"))
  }

  close() {
    if (this.desktop.matches || !this.element.classList.contains("expanded")) return
    this.expand(false)
    this.toggleTarget.focus()
  }

  theme() {
    this.applyTheme(document.documentElement.dataset.theme !== "wms-dark")
    try { localStorage.setItem("wms-theme", document.documentElement.dataset.theme) } catch {}
  }

  applyTheme(dark) {
    document.documentElement.dataset.theme = dark ? "wms-dark" : "wms"
    document.documentElement.dataset.agThemeMode = dark ? "dark" : "light"
    this.themeTarget.setAttribute("aria-pressed", dark)
  }
}
