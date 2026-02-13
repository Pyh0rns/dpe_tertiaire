import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["modal", "title", "activity", "surface", "consumption", "threshold", "thresholdMeta", "resultBox", "result", "match"]

  open(event) {
    const dataset = event.currentTarget?.dataset || {}
    const companyName = (dataset.companyName || "").trim()
    const nafCode = (dataset.nafCode || "").trim()
    const nafLabel = (dataset.nafLabel || "").trim()
    const surfaceUtile = (dataset.surfaceUtile || "").trim()
    const consoEfM2 = (dataset.consoEfM2 || "").trim()
    const threshold = (dataset.threshold || dataset.seuil2030 || "").trim()
    const thresholdSource = (dataset.thresholdSource || "").trim()
    const averageThreshold = (dataset.averageThreshold || "").trim()
    const activityThreshold = (dataset.activityThreshold || "").trim()
    const zone = (dataset.thresholdZone || dataset.seuilZone || "").trim()
    const altitude = (dataset.thresholdAltitude || dataset.seuilAltitude || "").trim()
    const categorie = (dataset.thresholdCategorie || dataset.seuilCategorie || "").trim()
    const sousCategorie = (dataset.thresholdSousCategorie || dataset.seuilSousCategorie || "").trim()
    const okRaw = (dataset.thresholdOk || dataset.seuilOk || "").trim()
    const matchType = (dataset.matchType || "").trim()

    this.titleTarget.textContent = companyName || "Entreprise"
    this.modalTarget.classList.remove("hidden")
    document.body.classList.add("overflow-hidden")

    if (nafLabel && nafCode) {
      this.activityTarget.textContent = `Activité principale : ${nafLabel} (${nafCode})`
    } else if (nafLabel) {
      this.activityTarget.textContent = `Activité principale : ${nafLabel}`
    } else if (nafCode) {
      this.activityTarget.textContent = `Code NAF : ${nafCode}`
    } else {
      this.activityTarget.textContent = "Code NAF indisponible."
    }

    this.surfaceTarget.textContent = surfaceUtile ? surfaceUtile : "N/A"
    this.consumptionTarget.textContent = consoEfM2 ? consoEfM2 : "N/A"
    this.thresholdTarget.textContent = threshold ? threshold : "N/A"
    this.thresholdMetaTarget.textContent = [zone || "H1a", altitude || "<400m", "kWhEF/m²/an"].join(" • ")

    const ok = okRaw === "true" ? true : okRaw === "false" ? false : null

    this.resultBoxTarget.classList.remove(
      "bg-emerald-50",
      "border-emerald-200",
      "text-emerald-900",
      "bg-rose-50",
      "border-rose-200",
      "text-rose-900"
    )

    if (ok === true) {
      this.resultBoxTarget.classList.add("bg-emerald-50", "border-emerald-200", "text-emerald-900")
      this.resultTarget.textContent = "Sous le seuil de référence (consommation <= seuil)."
    } else if (ok === false) {
      this.resultBoxTarget.classList.add("bg-rose-50", "border-rose-200", "text-rose-900")
      this.resultTarget.textContent = "Au-dessus du seuil de référence (consommation > seuil)."
    } else {
      this.resultTarget.textContent = "Comparaison impossible (données manquantes)."
    }

    const matchBits = []
    if (categorie) matchBits.push(categorie)
    if (sousCategorie) matchBits.push(sousCategorie)
    const matchLabel = matchBits.filter(Boolean).join(" / ")

    const matchTypeLabel = this.translateMatchType(matchType)
    const seuilMoyenLabel = averageThreshold ? `${averageThreshold} kWhEF/m²/an` : "N/A"
    const seuilRefLabel = threshold ? `${threshold} kWhEF/m²/an` : "N/A"
    const sourceLabel =
      thresholdSource === "naf_max" ? "NAF (max)" :
      thresholdSource === "avg_fallback" ? "moyen (fallback)" :
      (thresholdSource || "—")

    const details = []
    details.push(`Seuil de référence 2030 : ${seuilRefLabel} (${sourceLabel})`)
    details.push(`Seuil moyen (toutes activités) : ${seuilMoyenLabel}`)

    if (matchLabel) {
      details.push(`${matchLabel} (${matchTypeLabel})`)
    } else {
      details.push("Aucune correspondance NAF (seuil activité indisponible).")
    }

    this.matchTarget.textContent = details.join(" — ")
  }

  close() {
    this.modalTarget.classList.add("hidden")
    document.body.classList.remove("overflow-hidden")
  }

  stopPropagation(event) {
    event.stopPropagation()
  }

  translateMatchType(matchType) {
    const value = String(matchType || "").toLowerCase()
    if (value === "code") return "code exact"
    if (value === "prefix") return "préfixe"
    if (value === "division") return "division"
    if (value === "any") return "générique"
    return value || "inconnu"
  }
}
