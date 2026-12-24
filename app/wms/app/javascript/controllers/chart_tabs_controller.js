import { Controller } from "@hotwired/stimulus"

// Shows one panel of the stage chart (입고 / 출고).
export default class extends Controller {
  static targets = ["tab", "panel"]

  show({ params: { side } }) {
    this.tabTargets.forEach((tab) => tab.setAttribute("aria-pressed", tab.dataset.chartTabsSideParam === side))
    this.panelTargets.forEach((panel) => { panel.hidden = panel.dataset.side !== side })
  }
}
