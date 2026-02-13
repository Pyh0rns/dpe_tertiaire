require "csv"
require "net/http"
require "json"
require "resolv"
require "timeout"

def normalize_address(value)
  return nil if value.nil?

  str = value.to_s.downcase
  str = str.tr("àâäáãåçéèêëíìîïñóòôöõúùûüýÿ", "aaaaaaceeeeiiiinooooouuuuyy")
  str = str.gsub("œ", "oe").gsub("æ", "ae")
  str = str.tr("’'", "  ")
  str = str.tr("-", " ")
  str = str.gsub(/\bav\b/, "avenue")
  str = str.gsub(/\bbd\b/, "boulevard")
  str = str.gsub(/\bimp\b/, "impasse")
  str = str.gsub(/\ball\b/, "allee")
  str = str.gsub(/\bche\b/, "chemin")
  str = str.gsub(/\bpl\b/, "place")
  str = str.gsub(/\bsq\b/, "square")
  str = str.gsub(/\bres\b/, "residence")
  str = str.gsub(/\brte\b/, "route")
  str = str.gsub(/\s+/, " ").strip
  str
end

def normalize_naf_code(code)
  code.to_s.upcase.gsub(/[^0-9A-Z]/, "").presence
end

def api_available?
  return @api_available unless @api_available.nil?

  @api_available = begin
    Timeout.timeout(2) { Resolv.getaddress("recherche-entreprises.api.gouv.fr") }
    true
  rescue Resolv::ResolvError, SocketError
    false
  rescue Timeout::Error
    false
  end
end

def load_naf_labels
  labels = {}
  csv_path = Rails.root.join("db", "data", "code_naf.csv")
  return labels unless File.exist?(csv_path)

  CSV.foreach(csv_path, headers: true, encoding: "bom|utf-8") do |row|
    code = normalize_naf_code(row["code_naf"] || row["code"])
    label = (row["libelle_naf"] || row["libelle"]).to_s.strip
    next if code.blank? || label.blank?

    labels[code] = label
  end

  labels
rescue StandardError
  {}
end

def extract_company_status(result)
  result["etat_administratif"] ||
    result["etat_administratif_etablissement"] ||
    result.dig("etablissement", "etat_administratif") ||
    result.dig("unite_legale", "etat_administratif")
end

def extract_company_name(result)
  # Prefer the establishment trade name ("enseigne"/commercial name) over the legal name.
  [
    result.dig("etablissement", "enseigne"),
    result.dig("etablissement", "enseigne1"),
    result.dig("etablissement", "enseigne1_etablissement"),
    result.dig("etablissement", "nom_commercial"),
    result.dig("etablissement", "nom_commercial_etablissement"),
    result.dig("etablissement", "denomination_usuelle"),
    result["enseigne"],
    result["nom_commercial"],
    result["denomination_usuelle"],
    result["nom_complet"],
    result["denomination"],
    result["raison_sociale"],
    result["nom_raison_sociale"],
    result["nom"],
    result["sigle"]
  ].map { |v| v.to_s.strip.presence }.compact.first
end

def extract_company_naf_code(result)
  # Prefer establishment NAF when available (more accurate for the activity at this address).
  result["activite_principale_etablissement"] ||
    result["naf_etablissement"] ||
    result.dig("etablissement", "activite_principale") ||
    result.dig("etablissement", "activite_principale_etablissement") ||
    result.dig("etablissement", "naf") ||
    result.dig("siege", "activite_principale") ||
    result["activite_principale"] ||
    result["code_naf"] ||
    result["naf"]
end

def extract_company_naf_label(result)
  result["libelle_activite_principale_etablissement"] ||
    result.dig("etablissement", "libelle_activite_principale") ||
    result.dig("etablissement", "libelle_naf") ||
    result["libelle_activite_principale"] ||
    result["libelle_naf"] ||
    result["activite_principale_libelle"]
end

def build_result_address_blob(result)
  parts = []
  parts << result["adresse"]
  parts << result["adresse_complete"]
  parts << result.dig("siege", "adresse")
  parts << result.dig("siege", "adresse_complete")
  parts << result.dig("etablissement", "adresse")
  parts << result.dig("etablissement", "adresse_complete")

  Array(result["matching_etablissements"]).each do |etab|
    parts << etab["adresse"]
    parts << etab["adresse_complete"]
    parts << etab.dig("adresse", "libelle")
  end

  parts.compact.join(" ")
end

def extract_etablissement_name(etab)
  return nil if etab.blank?

  [
    etab["enseigne"],
    etab["enseigne1"],
    etab["enseigne1_etablissement"],
    etab["nom_commercial"],
    etab["denomination_usuelle"],
    etab["nom"]
  ].map { |v| v.to_s.strip.presence }.compact.first
end

def extract_etablissement_naf_code(etab)
  return nil if etab.blank?

  etab["activite_principale"] ||
    etab["activite_principale_etablissement"] ||
    etab["naf"] ||
    etab["code_naf"]
end

def extract_etablissement_naf_label(etab)
  return nil if etab.blank?

  etab["libelle_activite_principale"] ||
    etab["libelle_activite_principale_etablissement"] ||
    etab["libelle_naf"] ||
    etab["activite_principale_libelle"]
end

def score_etablissement_for_address(etab, numero_voie:, nom_rue:, code_postal:, commune:)
  score = 0.0

  status = etab["etat_administratif"].to_s.upcase
  score += 4.0 if status == "A" || status.include?("ACTIF")

  blob = normalize_address([etab["adresse"], etab["adresse_complete"], etab.dig("adresse", "libelle"), etab["code_postal"], etab["libelle_commune"]].compact.join(" "))
  expected_full = normalize_address([numero_voie, nom_rue, code_postal, commune].compact.join(" "))
  expected_street = normalize_address([numero_voie, nom_rue].compact.join(" "))
  expected_city = normalize_address([code_postal, commune].compact.join(" "))

  score += 10.0 if expected_full.present? && blob.include?(expected_full)
  score += 5.0 if expected_street.present? && blob.include?(expected_street)
  score += 3.0 if expected_city.present? && blob.include?(expected_city)
  score += 1.0 if code_postal.present? && blob.include?(code_postal.to_s.strip)

  score += 0.5 if extract_etablissement_name(etab).present?
  score += 0.5 if extract_etablissement_naf_code(etab).present?

  score
end

def pick_best_etablissement(result, numero_voie:, nom_rue:, code_postal:, commune:)
  etablissements = Array(result["matching_etablissements"])
  return nil if etablissements.empty?

  etablissements.max_by do |etab|
    score_etablissement_for_address(
      etab,
      numero_voie: numero_voie,
      nom_rue: nom_rue,
      code_postal: code_postal,
      commune: commune
    )
  end
end

def score_company_result_for_address(result, numero_voie:, nom_rue:, code_postal:, commune:)
  score = 0.0

  status = extract_company_status(result).to_s.upcase
  score += 5.0 if status == "A" || status.include?("ACTIF")

  blob = normalize_address(build_result_address_blob(result))
  expected_full = normalize_address([numero_voie, nom_rue, code_postal, commune].compact.join(" "))
  expected_street = normalize_address([numero_voie, nom_rue].compact.join(" "))
  expected_city = normalize_address([code_postal, commune].compact.join(" "))

  score += 12.0 if expected_full.present? && blob.include?(expected_full)
  score += 6.0 if expected_street.present? && blob.include?(expected_street)
  score += 4.0 if expected_city.present? && blob.include?(expected_city)
  score += 2.0 if code_postal.present? && blob.include?(code_postal.to_s.strip)

  # Slight preference for results that carry establishment-level NAF (often a better proxy for the on-site activity).
  score += 1.5 if result["activite_principale_etablissement"].present? || result.dig("etablissement", "activite_principale").present?

  # Tie-breakers
  score += 0.5 if extract_company_name(result).present?
  score += 0.5 if extract_company_naf_code(result).present?

  score
end

def fetch_company_from_api(address, numero_voie: nil, nom_rue: nil, code_postal: nil, commune: nil)
  uri = URI("https://recherche-entreprises.api.gouv.fr/search")
  uri.query = URI.encode_www_form(q: address, page: 1, per_page: 10)
  response = Net::HTTP.get_response(uri)
  return nil unless response.is_a?(Net::HTTPSuccess)

  data = JSON.parse(response.body.to_s)
  results = Array(data["results"])
  return nil if results.empty?

  best =
    results.max_by do |result|
      score_company_result_for_address(
        result,
        numero_voie: numero_voie,
        nom_rue: nom_rue,
        code_postal: code_postal,
        commune: commune
      )
    end || results.first

  # If the API returns matching establishments, take the best one for the given address
  # and use its trade name/NAF (often much closer to the actual on-site activity).
  best_etab = pick_best_etablissement(
    best,
    numero_voie: numero_voie,
    nom_rue: nom_rue,
    code_postal: code_postal,
    commune: commune
  )

  name = extract_etablissement_name(best_etab) || extract_company_name(best)

  naf_code = extract_etablissement_naf_code(best_etab) || extract_company_naf_code(best)
  naf_label = extract_etablissement_naf_label(best_etab) || extract_company_naf_label(best)

  {
    nom_entreprise: name.to_s.strip.presence,
    naf_code: normalize_naf_code(naf_code),
    naf_label: naf_label.to_s.strip.presence
  }
rescue StandardError
  nil
end

def import_dpe
  # csv_path = Rails.root.join("db", "data", "dpe01tertiaire_filtre.csv")
  csv_path = Rails.root.join("db", "data", "dpe01tertiaire_h1a.csv")
  unless File.exist?(csv_path)
    warn "CSV introuvable: #{csv_path}"
    exit 1
  end

  DpeTertiaire.delete_all

  batch = []
  now = Time.current

  CSV.foreach(csv_path, headers: true, encoding: "bom|utf-8") do |row|
    attrs = row.to_h
    if attrs["coordonnee_cartographique_x_ban"].present?
      attrs["coordonnee_cartographique_x_ban"] = attrs["coordonnee_cartographique_x_ban"].to_f
    else
      attrs["coordonnee_cartographique_x_ban"] = nil
    end

    if attrs["coordonnee_cartographique_y_ban"].present?
      attrs["coordonnee_cartographique_y_ban"] = attrs["coordonnee_cartographique_y_ban"].to_f
    else
      attrs["coordonnee_cartographique_y_ban"] = nil
    end

    base_address = attrs["adresse_ban"].presence || attrs["adresse_complete_brut"].presence
    attrs["normalized_address_simple"] = normalize_address(base_address)

    attrs["created_at"] = now
    attrs["updated_at"] = now
    batch << attrs

    if batch.size >= 1000
      DpeTertiaire.insert_all!(batch)
      batch.clear
    end
  end

  DpeTertiaire.insert_all!(batch) if batch.any?
end

def enrich_dpe_companies
  return if ENV["SKIP_COMPANY_ENRICH"].to_s == "1"
  return unless Rails.env.development?

  naf_labels = load_naf_labels
  cache_path_v2 = Rails.root.join("tmp", "company_api_cache_v2.json")
  cache_path_v1 = Rails.root.join("tmp", "company_api_cache.json")

  # We key the cache by a normalized address to avoid punctuation/accents issues.
  cache = {}
  [cache_path_v1, cache_path_v2].each do |path|
    next unless File.exist?(path)

    begin
      parsed = JSON.parse(path.read)
      parsed.each do |raw_key, value|
        norm_key = normalize_address(raw_key)
        next if norm_key.blank?
        next if value.blank?

        # Keep the newest value when both caches have the same normalized key.
        cache[norm_key] = value
      end
    rescue JSON::ParserError
      next
    end
  end

  total = DpeTertiaire.count
  processed = 0
  updated = 0

  puts "Enrichissement via API (recherche-entreprises.api.gouv.fr) — #{total} lignes…"
  puts "API indisponible (DNS) — enrichissement via cache uniquement." unless api_available?

  relation =
    if ENV["FORCE_COMPANY_ENRICH"].to_s == "1"
      DpeTertiaire.all
    else
      DpeTertiaire.where("nom_entreprise IS NULL OR nom_entreprise = '' OR naf_code IS NULL OR naf_code = '' OR naf_label IS NULL OR naf_label = ''")
    end

  relation.find_each(batch_size: 100) do |dpe|
    processed += 1

    fallback_address = dpe.adresse_ban.presence || dpe.adresse_complete_brut.presence
    query_address = [
      dpe.numero_voie_ban,
      dpe.nom_rue_ban,
      dpe.code_postal_ban,
      dpe.nom_commune_ban
    ].map { |v| v.to_s.strip.presence }.compact.join(" ").presence || fallback_address
    next if query_address.blank?

    key = normalize_address(query_address)
    info = cache[key]
    # Some cached rows were keyed by the raw BAN address, so try that too.
    if info.blank? && fallback_address.present?
      info = cache[normalize_address(fallback_address)]
    end
    called_api = false
    if info.blank? && api_available?
      info = fetch_company_from_api(
        query_address,
        numero_voie: dpe.numero_voie_ban,
        nom_rue: dpe.nom_rue_ban,
        code_postal: dpe.code_postal_ban,
        commune: dpe.nom_commune_ban
      )
      called_api = true
    end

    if info.present?
      cache[key] = info
      naf_code = normalize_naf_code(info["naf_code"] || info[:naf_code])
      naf_label = (info["naf_label"] || info[:naf_label]).presence || naf_labels[naf_code]
      nom_entreprise = (info["nom_entreprise"] || info[:nom_entreprise]).presence

      dpe.update_columns(
        nom_entreprise: nom_entreprise,
        naf_code: naf_code,
        naf_label: naf_label,
        updated_at: Time.current
      )
      updated += 1
    end

    if (processed % 25).zero?
      puts "… #{processed} traitées (#{updated} mises à jour)"
      cache_path_v2.write(JSON.pretty_generate(cache))
    end

    sleep 0.2 if called_api
  end

  cache_path_v2.write(JSON.pretty_generate(cache))
  puts "Terminé: #{updated} lignes enrichies."
rescue StandardError => e
  warn "⚠️ Enrichissement ignoré: #{e.class} #{e.message}"
end

def import_dvf
  csv_path = Rails.root.join("db", "data", "local_industriel_1000_addr.csv")
  unless File.exist?(csv_path)
    warn "CSV introuvable: #{csv_path}"
    exit 1
  end

  DvfTertiaire.delete_all

  batch = []
  now = Time.current

  CSV.foreach(csv_path, headers: true, encoding: "bom|utf-8") do |row|
    attrs = row.to_h
    next unless attrs["code_departement"].to_s.strip == "59"

    %w[valeur_fonciere surface_reelle_bati surface_terrain longitude latitude].each do |key|
      if attrs[key].present?
        attrs[key] = attrs[key].to_f
      else
        attrs[key] = nil
      end
    end

    attrs["normalized_address_simple"] = normalize_address(attrs["normalized_address"].presence || attrs["raw_address"])

    attrs["created_at"] = now
    attrs["updated_at"] = now
    batch << attrs

    if batch.size >= 1000
      DvfTertiaire.insert_all!(batch)
      batch.clear
    end
  end

  DvfTertiaire.insert_all!(batch) if batch.any?
end

import_dpe
enrich_dpe_companies
import_dvf
