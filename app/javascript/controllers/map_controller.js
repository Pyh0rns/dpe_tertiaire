import { Controller } from "@hotwired/stimulus"
import * as L from "leaflet"
import proj4 from "proj4"

export default class extends Controller {
  static values = {
    endpoint: String,
  }

  connect() {
    this.setupMap()
  }

  setupMap() {
    const Leaflet = L.default || L
    const Proj4 = proj4?.default || proj4

    if (!Leaflet || !Leaflet.map) {
      console.warn("Leaflet not available")
      return
    }

    const map = Leaflet.map(this.element, { zoomControl: true })
    map.setView([46.7, 2.4], 6)

    delete Leaflet.Icon.Default.prototype._getIconUrl
    Leaflet.Icon.Default.mergeOptions({
      iconRetinaUrl: "https://unpkg.com/leaflet@1.9.4/dist/images/marker-icon-2x.png",
      iconUrl: "https://unpkg.com/leaflet@1.9.4/dist/images/marker-icon.png",
      shadowUrl: "https://unpkg.com/leaflet@1.9.4/dist/images/marker-shadow.png",
    })

    Leaflet.tileLayer("https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png", {
      attribution: "© OpenStreetMap contributors",
      maxZoom: 19,
    }).addTo(map)

    if (Proj4?.defs) {
      Proj4.defs(
        "EPSG:2154",
        "+proj=lcc +lat_1=49 +lat_2=44 +lat_0=46.5 +lon_0=3 +x_0=700000 +y_0=6600000 +ellps=GRS80 +towgs84=0,0,0,0,0,0,0 +units=m +no_defs"
      )
    } else {
      console.warn("Proj4 not available, will only plot lat/lon points")
    }

    const markers = []

    fetch(this.endpointValue)
      .then((response) => response.json())
      .then((points) => {
        console.log("Map points:", points.length)
        points.forEach((point) => {
          const x = parseFloat(point.x)
          const y = parseFloat(point.y)
          if (Number.isNaN(x) || Number.isNaN(y)) return

          let lat
          let lon

          if (Math.abs(x) <= 180 && Math.abs(y) <= 90) {
            lon = x
            lat = y
          } else if (Proj4) {
            const converted = Proj4("EPSG:2154", "EPSG:4326", [x, y])
            lon = converted[0]
            lat = converted[1]
          } else {
            return
          }

          if (!Number.isFinite(lat) || !Number.isFinite(lon)) return

          const marker = Leaflet.marker([lat, lon])
          if (point.label) marker.bindPopup(point.label)
          marker.addTo(map)
          markers.push(marker)
        })

        if (markers.length) {
          const group = Leaflet.featureGroup(markers)
          map.fitBounds(group.getBounds().pad(0.2))
        }
      })
      .catch(() => {
        // leave map empty if data fetch fails
      })
  }
}
