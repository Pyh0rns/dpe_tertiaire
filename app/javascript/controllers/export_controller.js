import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["button"]

  start(event) {
    event.preventDefault()

    const etiquette = this.element.dataset.etiquette || ""
    const year = this.element.dataset.year || ""
    const departement = this.element.dataset.departement || ""

    this.buttonTarget.disabled = true
    this.buttonTarget.classList.add("opacity-60", "cursor-not-allowed")

    fetch("/dpe_tertiaires/export_start", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-CSRF-Token": this.getToken(),
      },
      body: JSON.stringify({ etiquette_dpe: etiquette, annee_dpe: year, departement: departement }),
    })
      .then((response) => response.json())
      .then((data) => {
        if (!data?.job_id) throw new Error("job_id missing")
        this.pollStatus(data.job_id)
      })
      .catch(() => {
        this.buttonTarget.disabled = false
        this.buttonTarget.classList.remove("opacity-60", "cursor-not-allowed")
      })
  }

  pollStatus(jobId) {
    fetch(`/dpe_tertiaires/export_status?job_id=${encodeURIComponent(jobId)}`)
      .then((response) => response.json())
      .then((data) => {
        if (data?.done) {
          if (!data?.error) {
            window.location.href = `/dpe_tertiaires/export_download?job_id=${encodeURIComponent(jobId)}`
          }

          this.buttonTarget.disabled = false
          this.buttonTarget.classList.remove("opacity-60", "cursor-not-allowed")
          return
        }

        setTimeout(() => this.pollStatus(jobId), 1000)
      })
      .catch(() => {
        this.buttonTarget.disabled = false
        this.buttonTarget.classList.remove("opacity-60", "cursor-not-allowed")
      })
  }

  getToken() {
    const meta = document.querySelector("meta[name='csrf-token']")
    return meta ? meta.content : ""
  }
}
