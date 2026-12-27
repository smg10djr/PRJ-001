import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  open({ currentTarget }) {
    const dialog = document.getElementById(currentTarget.dataset.editor)
    const form = dialog.querySelector("form")
    form.reset()
    const values = JSON.parse(currentTarget.dataset.values)
    for (const [key, value] of Object.entries(values)) {
      const input = form.elements.namedItem(key)
      if (input) input.value = value ?? ""
    }
    dialog.querySelector("[data-heading]").textContent = currentTarget.dataset.heading
    for (const input of form.querySelectorAll("[data-key]")) {
      input.readOnly = Boolean(values[input.name])
    }
    dialog.showModal()
    form.querySelector("input:not([type=hidden]):not([readonly]),textarea,select")?.focus()
  }

  close(event) {
    event.currentTarget.closest("dialog").close()
  }
}
