import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["toggle", "theme", "menu", "dialog", "query", "results", "system"]

  connect() {
    this.desktop = matchMedia("(min-width: 64rem)")
    // UI-DESIGN-09: on a calm screen the menu button folds the menu to an icon rail, and the browser remembers that.
    this.calm = document.body.classList.contains("look-calm")
    this.reset = () => this.expand(this.desktop.matches && !(this.calm && this.railed()))
    this.desktop.addEventListener("change", this.reset)
    this.reset()
    let dark = false
    try { dark = localStorage.getItem("wms-theme") === "wms-dark" } catch {}
    this.applyTheme(dark)
  }

  disconnect() {
    clearTimeout(this.timer)
    this.desktop.removeEventListener("change", this.reset)
  }

  expand(open) {
    this.element.classList.toggle("expanded", open)
    this.toggleTarget.setAttribute("aria-expanded", open)
    if (open) this.revealSystem()
  }

  revealSystem() {
    // The rail has no room for the lower menu: opening it opens the menu.
    if (this.calm && this.desktop.matches && this.hasSystemTarget && this.systemTarget.open && !this.element.classList.contains("expanded")) { this.expand(true); return }
    if (!this.hasSystemTarget || !this.systemTarget.open || !this.systemTarget.clientHeight) return
    const branch = this.systemTarget
    const nav = branch.closest("nav")
    const item = branch.offsetHeight <= nav.clientHeight ? branch : branch.querySelector('[aria-current="page"]') || branch.querySelector("summary")
    const bounds = nav.getBoundingClientRect()
    const row = item.getBoundingClientRect()
    if (row.bottom > bounds.bottom) nav.scrollTop += row.bottom - bounds.bottom + 12
    else if (row.top < bounds.top) nav.scrollTop += row.top - bounds.top
  }

  railed() {
    try { return localStorage.getItem("wms-menu") === "rail" } catch { return false }
  }

  toggle() {
    const open = !this.element.classList.contains("expanded")
    this.expand(open)
    if (!this.calm || !this.desktop.matches) return
    try { localStorage.setItem("wms-menu", open ? "full" : "rail") } catch {}
  }

  // Closes the open alert and user menus on a click outside them.
  closeMenus({ target }) {
    this.menuTargets.forEach((menu) => { if (!menu.contains(target)) menu.open = false })
  }

  shortcut(event) {
    if (!(event.ctrlKey || event.metaKey) || event.key?.toLowerCase() !== "k") return
    event.preventDefault()
    if (!this.dialogTarget.open) this.search()
  }

  search() {
    this.queryTarget.value = ""
    this.resultsTarget.replaceChildren()
    this.dialogTarget.showModal()
    this.load()
  }

  closeSearch() {
    this.dialogTarget.close()
  }

  find() {
    clearTimeout(this.timer)
    this.timer = setTimeout(() => this.load(), 200)
  }

  // The rows are HTML rendered (and escaped) by /ui/search. An answer that arrives after a newer question is dropped.
  async load() {
    const text = this.queryTarget.value
    try {
      const response = await fetch(`/ui/search?q=${encodeURIComponent(text)}`, { headers: { Accept: "text/html" } })
      if (response.redirected) { location.reload(); return }
      if (!response.ok) throw new Error(response.status)
      const html = await response.text()
      if (text === this.queryTarget.value) this.resultsTarget.innerHTML = html
    } catch {
      this.resultsTarget.textContent = "검색하지 못했습니다. 잠시 뒤 다시 시도하세요."
    }
  }

  openFirst(event) {
    event.preventDefault()
    this.resultsTarget.querySelector("a")?.click()
  }

  close() {
    const menu = this.menuTargets.find((item) => item.open)
    if (menu) {
      menu.open = false
      menu.querySelector("summary").focus()
      return
    }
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
