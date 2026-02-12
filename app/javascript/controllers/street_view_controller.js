import { Controller } from "@hotwired/stimulus"
import proj4 from "proj4"

export default class extends Controller {
  static targets = ["modal", "frame", "title", "link"]

  stopPropagation(event) {
    event.stopPropagation()
  }

  open(event) {
    const detail = event.detail || {}
    const dataset = event.currentTarget?.dataset || {}

    let lat = detail.lat
    let lon = detail.lon

    if (lat === undefined || lon === undefined) {
      const x = parseFloat(dataset.x)
      const y = parseFloat(dataset.y)

      if (!Number.isNaN(x) && !Number.isNaN(y)) {
        if (Math.abs(x) <= 180 && Math.abs(y) <= 90) {
          lon = x
          lat = y
        } else {
          const Proj4 = proj4?.default || proj4
          if (Proj4) {
            const converted = Proj4("EPSG:2154", "EPSG:4326", [x, y])
            lon = converted[0]
            lat = converted[1]
          }
        }
      }
    }

    if (!Number.isFinite(lat) || !Number.isFinite(lon)) return

    const label = detail.label || dataset.label || "Street view"
    const url = `https://www.mapillary.com/app/?lat=${lat}&lng=${lon}&z=17`

    this.titleTarget.textContent = label
    this.frameTarget.src = url
    this.linkTarget.href = url

    this.modalTarget.classList.remove("hidden")
    document.body.classList.add("overflow-hidden")
  }

  close() {
    this.frameTarget.src = "about:blank"
    this.modalTarget.classList.add("hidden")
    document.body.classList.remove("overflow-hidden")
  }
}
