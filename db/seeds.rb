require "csv"
require "net/http"
require "json"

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

def fetch_company_from_api(address)
  uri = URI("https://recherche-entreprises.api.gouv.fr/search")
  uri.query = URI.encode_www_form(q: address, page: 1, per_page: 1)
  response = Net::HTTP.get_response(uri)
  return nil unless response.is_a?(Net::HTTPSuccess)

  data = JSON.parse(response.body.to_s)
  result = Array(data["results"]).first || {}

  name = result["nom_complet"] || result["denomination"] || result["raison_sociale"] ||
         result["nom_raison_sociale"] || result["nom"] || result["sigle"]

  naf_code = result["activite_principale"] || result["code_naf"] || result["naf"]
  naf_label = result["libelle_activite_principale"] || result["libelle_naf"] || result["activite_principale_libelle"]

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
  cache_path = Rails.root.join("tmp", "company_api_cache.json")
  cache = {}
  if File.exist?(cache_path)
    begin
      cache = JSON.parse(cache_path.read)
    rescue JSON::ParserError
      cache = {}
    end
  end

  total = DpeTertiaire.count
  processed = 0
  updated = 0

  puts "Enrichissement via API (recherche-entreprises.api.gouv.fr) — #{total} lignes…"

  DpeTertiaire
    .where("nom_entreprise IS NULL OR nom_entreprise = '' OR naf_code IS NULL OR naf_code = '' OR naf_label IS NULL OR naf_label = ''")
    .find_each(batch_size: 100) do |dpe|
    processed += 1

    address = dpe.adresse_ban.presence || dpe.adresse_complete_brut.presence
    next if address.blank?

    key = address.to_s.strip.downcase
    info = cache[key]
    called_api = false
    if info.blank?
      info = fetch_company_from_api(address)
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
      cache_path.write(JSON.pretty_generate(cache))
    end

    sleep 0.2 if called_api
  end

  cache_path.write(JSON.pretty_generate(cache))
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
