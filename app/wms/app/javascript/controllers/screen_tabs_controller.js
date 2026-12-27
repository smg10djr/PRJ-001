import { Controller } from "@hotwired/stimulus"

const KEY = "wms-tabs"
// Text typed on a screen that was left for another tab: { path: { url, values: { input id: text } } }. Kept in this
// window's memory only, never in the browser storage.
let drafts = {}
let draftOwner = null

// UI-TABS-01: the screens opened from the menu, as tabs above the page. A tab is a menu path and the last address seen
// on that screen (search conditions, selected line); going to it is an ordinary Turbo visit, so the server reads the
// data and checks the permission again. The names, and which screens may be shown, come from the menu of the page just rendered.
export default class extends Controller {
  static targets = ["nav", "list", "item"]
  static values = { subject: String }

  connect() {
    this.names = new Map(Array.from(this.navTarget.querySelectorAll("a"), (a) => [a.pathname, (a.querySelector("span") || a).textContent.trim()]))
    this.active = this.screenOf(location.pathname)
    this.tabs = { "/ui": "/ui", ...this.read() }
    for (const path of Object.keys(this.tabs)) if (!this.names.has(path)) delete this.tabs[path]
    if (this.active) this.tabs[this.active] = location.pathname + location.search
    this.save()
    this.render()
    this.restoreDraft()
  }

  // /ui/masters/products belongs to /ui/masters. The menu marks the current link itself when the path differs (/ui/system).
  screenOf(path) {
    if (this.names.has(path)) return path
    const parent = [...this.names.keys()].find((name) => name !== "/ui" && path.startsWith(`${name}/`))
    return parent || (path === location.pathname && this.navTarget.querySelector("a[aria-current=page]")?.pathname) || null
  }

  // Another user's tabs are never shown: an address can hold search conditions.
  read() {
    try {
      const saved = JSON.parse(sessionStorage.getItem(KEY))
      return saved?.subject === this.subjectValue ? saved.tabs : {}
    } catch { return {} }
  }

  save() {
    try { sessionStorage.setItem(KEY, JSON.stringify({ subject: this.subjectValue, tabs: this.tabs })) } catch {}
  }

  render() {
    this.listTarget.replaceChildren(...Object.entries(this.tabs).map(([path, url]) => {
      const item = this.itemTarget.content.firstElementChild.cloneNode(true)
      const link = item.querySelector("a")
      const close = item.querySelector("button")
      const name = this.names.get(path)
      link.href = url
      link.textContent = name
      link.dataset.path = path
      if (path === this.active) link.setAttribute("aria-current", "page")
      if (path === "/ui") close.remove()
      else {
        close.dataset.path = path
        close.setAttribute("aria-label", `${name} 탭 닫기`)
      }
      return item
    }))
    // The room for the tabs and the width of the names change after this: the menu folds, the font arrives.
    this.observer?.disconnect()
    this.observer = new ResizeObserver(() => this.reveal())
    for (const element of [this.listTarget, ...this.listTarget.children]) this.observer.observe(element)
  }

  disconnect() {
    this.observer?.disconnect()
  }

  reveal() {
    const current = this.listTarget.querySelector("[aria-current]")?.parentElement
    if (!current) return
    const list = this.listTarget
    list.scrollLeft = current.offsetLeft - list.offsetLeft - (list.clientWidth - current.offsetWidth) / 2
  }

  // The tab of the screen on display does nothing, so typed text is not lost by a click on it.
  stay(event) {
    if (event.currentTarget.dataset.path === this.active && !this.newWindow(event)) event.preventDefault()
  }

  // A menu item whose tab is open goes to the tab as it was left. The item of the current screen opens it afresh.
  menu(event) {
    const path = event.target.closest("a")?.pathname
    if (!path || path === this.active || !this.tabs[path] || this.newWindow(event)) return
    event.preventDefault()
    window.Turbo.visit(this.tabs[path])
  }

  newWindow(event) {
    return event.ctrlKey || event.metaKey || event.shiftKey || event.altKey
  }

  close({ currentTarget }) {
    const path = currentTarget.dataset.path
    const paths = Object.keys(this.tabs)
    const at = paths.indexOf(path)
    delete this.tabs[path]
    delete drafts[path]
    this.save()
    if (path === this.active) {
      this.active = null // nothing of a closed screen is kept
      window.Turbo.visit(this.tabs[paths[at + 1] || paths[at - 1]])
      return
    }
    this.render()
    this.listTarget.querySelector("[aria-current], a")?.focus()
  }

  // A form that was sent may have been carried out even if its answer was not seen: its text must not come back under
  // a new request key (E3).
  sent({ target }) {
    target.dataset.sent = "1"
  }

  leave({ detail }) {
    const next = this.screenOf(new URL(detail.url).pathname)
    if (!this.active || next === this.active) return
    const values = {}
    for (const input of document.querySelectorAll(".wms-main form :is(input, textarea, select)[id]")) {
      if (["hidden", "checkbox", "radio", "password", "file"].includes(input.type) || input.closest("dialog, .ag-root-wrapper, [data-sent], [data-form-state=error]")) continue
      const initial = input.options ? (Array.from(input.options).find((o) => o.defaultSelected) || input.options[0])?.value : input.defaultValue
      if (input.value !== initial) values[input.id] = input.value
    }
    draftOwner = this.subjectValue
    drafts[this.active] = { url: this.tabs[this.active], values }
  }

  restoreDraft() {
    if (draftOwner !== this.subjectValue) drafts = {}
    const draft = drafts[this.active]
    delete drafts[this.active]
    if (draft?.url !== this.tabs[this.active]) return
    for (const [id, value] of Object.entries(draft.values)) {
      const input = document.getElementById(id)
      if (input) input.value = value
    }
  }

  // Logout: the next user of this window starts without tabs.
  forget() {
    drafts = {}
    this.active = null
    try { sessionStorage.removeItem(KEY) } catch {}
  }
}
