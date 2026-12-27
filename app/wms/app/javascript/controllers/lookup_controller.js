import { Controller } from "@hotwired/stimulus"

// UI-LOOKUP-01: the common lookup window. LookupFieldComponent renders the fields, the layout the one window, /ui/lookup its rows.
export default class extends Controller {
  static targets = ["dialog", "title", "query", "results"]

  // Enter in the field or its magnifier. A text that is not a chosen row becomes the condition.
  open(event) {
    if (event.isComposing) return // the Enter that ends a Korean syllable
    event.preventDefault()
    this.field = event.currentTarget.closest("[data-lookup]")
    this.popover = this.field.closest("[popover]") // the window closes the filter it was opened from
    const [text, value] = this.inputs(this.field)
    this.queryTarget.value = value.value ? "" : text.value
    this.titleTarget.textContent = `${this.field.dataset.title} 조회`
    this.dialogTarget.showModal()
    this.queryTarget.focus()
    this.load()
  }

  inputs(field) {
    return field.querySelectorAll("input")
  }

  close() {
    this.dialogTarget.close()
  }

  closed() {
    this.popover?.showPopover()
    this.inputs(this.field)[0].select() // typing replaces the whole name
  }

  search(event) {
    if (event.isComposing) return
    event.preventDefault()
    this.load()
  }

  // The rows are HTML rendered (and escaped) by /ui/lookup. The pair is that of the form, when it has one. A late answer is dropped.
  async load() {
    const url = new URL(this.field.dataset.url, location.href)
    const form = this.inputs(this.field)[0].form
    for (const name of ["warehouse_id", "owner_id"]) {
      const value = form.elements[name]?.value
      if (value) url.searchParams.set(name, value)
    }
    url.searchParams.set("q", this.queryTarget.value)
    this.latest = url.href
    this.resultsTarget.replaceChildren()
    let html
    try {
      const response = await fetch(url, { headers: { Accept: "text/html" } })
      if (response.redirected) { location.reload(); return }
      if (!response.ok && response.status !== 403) throw new Error(response.status)
      html = await response.text()
    } catch {}
    if (this.latest !== url.href) return
    if (html === undefined) this.resultsTarget.textContent = "조회하지 못했습니다. 잠시 뒤 다시 시도하세요."
    else this.resultsTarget.innerHTML = html
  }

  // Up and down keys walk the rows; Enter on a row chooses it.
  move(event) {
    const rows = [...this.resultsTarget.querySelectorAll("button")]
    if (!rows.length) return
    event.preventDefault()
    const next = rows.indexOf(document.activeElement) + (event.key === "ArrowUp" ? -1 : 1)
    if (next < 0) this.queryTarget.focus()
    else rows[Math.min(next, rows.length - 1)].focus()
  }

  pick({ currentTarget }) {
    const [text, value] = this.inputs(this.field)
    text.value = currentTarget.dataset.text
    value.value = currentTarget.dataset.id
    text.setCustomValidity("")
    const send = "submit" in this.field.dataset
    this.close()
    if (send) text.form.requestSubmit()
  }

  // Typing takes the choice back: the name in the box and the number that is sent never differ.
  typed({ currentTarget }) {
    this.inputs(currentTarget.closest("[data-lookup]"))[1].value = ""
    currentTarget.setCustomValidity("")
  }

  check(event) {
    for (const field of event.target.querySelectorAll("[data-lookup]")) {
      const [text, value] = this.inputs(field)
      if (!text.value.trim() || value.value) continue
      event.preventDefault()
      event.stopImmediatePropagation()
      text.setCustomValidity("돋보기를 눌러 목록에서 고르세요.")
      text.reportValidity()
      return
    }
  }
}
