# frozen_string_literal: true

require "net/http"
require "json"
require "csv"
require "digest"
require "securerandom"
require "fileutils"
require "cgi"

class DpeTertiairesController < ApplicationController
  MAP_LIMIT = 2000
  TABLE_LIMIT = 200
  TOP_LIMIT = 10
  DEFAULT_VA_ZONE = "H1a"
  DEFAULT_VA_ALTITUDE = "<400m"

  def index
    @selected_etiquette = params[:etiquette_dpe].presence
    @selected_year = params[:annee_dpe].presence
    @selected_departement = params[:departement].presence
    scope = DpeTertiaire.all
    scope = scope.where(etiquette_dpe: @selected_etiquette) if @selected_etiquette
    scope = scope.where(code_departement_ban: @selected_departement) if @selected_departement
    if @selected_year
      scope = scope.where("substr(date_etablissement_dpe, 1, 4) = ?", @selected_year)
    end

    @etiquettes = DpeTertiaire.distinct.order(:etiquette_dpe).pluck(:etiquette_dpe).compact
    @departements = DpeTertiaire.distinct.pluck(:code_departement_ban).compact.sort
    @years = DpeTertiaire
      .where.not(date_etablissement_dpe: [nil, ""])
      .pluck(Arel.sql("distinct substr(date_etablissement_dpe, 1, 4)"))
      .compact
      .sort

    # Avoid memoizing thresholds data across deploys/JSON regenerations.
    thresholds = DecretTertiaire::ValeursAbsolues.new
    avg_seuil = thresholds.average_threshold_2030

    naf_memo = {}
    @top_exceeders = top_exceeders_for_scope(scope, thresholds, avg_seuil, naf_memo)
    @dpe_tertiaires = scope.limit(TABLE_LIMIT).to_a

    @modal_payload_by_id = {}
    dpes_for_modal = (@dpe_tertiaires + @top_exceeders.map { |h| h[:dpe] }).uniq { |d| d.id }
    dpes_for_modal.each do |dpe|
      conso = dpe.conso_ef_kwh_m2_an
      match = if dpe.naf_code.present?
        naf_memo[dpe.naf_code] ||= thresholds.resolve_for_naf(dpe.naf_code)
      end
      seuil_activite = match&.dig(:seuil_2030)

      seuil_reference =
        if avg_seuil.present? && seuil_activite.present?
          [avg_seuil.to_f, seuil_activite.to_f].max
        else
          (seuil_activite.presence || avg_seuil)
        end

      seuil_reference_source =
        if seuil_reference.blank?
          nil
        elsif avg_seuil.present? && seuil_activite.present?
          (seuil_activite.to_f > avg_seuil.to_f) ? "activite" : "moyen"
        elsif seuil_activite.present?
          "activite"
        else
          "moyen"
        end

      ok = if conso.present? && seuil_reference.present?
        conso <= seuil_reference.to_f
      else
        nil
      end

      @modal_payload_by_id[dpe.id] = {
        conso_ef_m2: conso,
        seuil_moyen_2030: avg_seuil,
        seuil_2030: seuil_activite,
        seuil_reference_2030: seuil_reference,
        seuil_reference_source: seuil_reference_source,
        ok: ok,
        categorie: match&.dig(:categorie_activite),
        sous_categorie: match&.dig(:sous_categorie),
        match_type: match&.dig(:match_type),
        zone: DEFAULT_VA_ZONE,
        altitude: DEFAULT_VA_ALTITUDE
      }
    end

    @map_points_endpoint = map_points_dpe_tertiaires_path(
      etiquette_dpe: @selected_etiquette,
      annee_dpe: @selected_year,
      departement: @selected_departement
    )

    @address_matches = scope
      .where.not(normalized_address_simple: [nil, ""])
      .joins("INNER JOIN dvf_tertiaires ON dvf_tertiaires.normalized_address_simple = dpe_tertiaires.normalized_address_simple")
      .select(
        "dpe_tertiaires.adresse_ban AS address",
        "dpe_tertiaires.etiquette_dpe AS dpe_etiquette",
        "dpe_tertiaires.date_etablissement_dpe AS dpe_date",
        "dvf_tertiaires.valeur_fonciere AS dvf_valeur",
        "dvf_tertiaires.surface_reelle_bati AS dvf_surface",
        "dvf_tertiaires.date_mutation AS dvf_date"
      )
      .limit(TABLE_LIMIT)
  end

  def map_points
    selected_etiquette = params[:etiquette_dpe].presence
    selected_year = params[:annee_dpe].presence
    selected_departement = params[:departement].presence
    scope = DpeTertiaire.all
    scope = scope.where(etiquette_dpe: selected_etiquette) if selected_etiquette
    scope = scope.where(code_departement_ban: selected_departement) if selected_departement
    if selected_year
      scope = scope.where("substr(date_etablissement_dpe, 1, 4) = ?", selected_year)
    end

    points = scope
      .where.not(coordonnee_cartographique_x_ban: nil)
      .where.not(coordonnee_cartographique_y_ban: nil)
      .limit(MAP_LIMIT)
      .pluck(:coordonnee_cartographique_x_ban, :coordonnee_cartographique_y_ban, :adresse_ban, :etiquette_dpe)
      .map do |x, y, adresse, etiquette|
        {
          x: x,
          y: y,
          label: [adresse, etiquette].compact.join(" • ")
        }
      end

    render json: points
  end

  def export_start
    selected_etiquette = params[:etiquette_dpe].presence
    selected_year = params[:annee_dpe].presence
    selected_departement = params[:departement].presence

    scope = DpeTertiaire.all
    scope = scope.where(etiquette_dpe: selected_etiquette) if selected_etiquette
    scope = scope.where(code_departement_ban: selected_departement) if selected_departement
    if selected_year
      scope = scope.where("substr(date_etablissement_dpe, 1, 4) = ?", selected_year)
    end

    job_id = SecureRandom.hex(12)
    export_dir = Rails.root.join("tmp", "exports")
    FileUtils.mkdir_p(export_dir)
    file_path = export_dir.join("dpe_export_#{job_id}.csv")

    total = scope.count
    Rails.cache.write(export_progress_key(job_id), { progress: 0, total: total, done: false }, expires_in: 1.hour)

    Thread.new do
      begin
        headers = [
          "date_dpe",
          "etiquette_dpe",
          "adresse_ban",
          "commune",
          "surface_utile",
          "nom_entreprise",
          "statut_entreprise"
        ]

        memo = {}
        processed = 0

        CSV.open(file_path, "w", write_headers: true, headers: headers) do |csv_builder|
          scope.find_each(batch_size: 500) do |dpe|
            info = company_info_cached(dpe.adresse_ban, memo)
            csv_builder << [
              dpe.date_etablissement_dpe,
              dpe.etiquette_dpe,
              dpe.adresse_ban,
              dpe.nom_commune_ban.presence || dpe.nom_commune_brut,
              dpe.surface_utile,
              info[:name],
              translate_status(info[:status])
            ]

            processed += 1
            if (processed % 25).zero? || processed == total
              percent = total.positive? ? ((processed.to_f / total) * 100).round : 100
              Rails.cache.write(
                export_progress_key(job_id),
                { progress: percent, total: total, done: false },
                expires_in: 1.hour
              )
            end
          end
        end

        Rails.cache.write(
          export_progress_key(job_id),
          { progress: 100, total: total, done: true, file: file_path.to_s },
          expires_in: 1.hour
        )
      rescue StandardError => e
        Rails.cache.write(
          export_progress_key(job_id),
          { progress: 0, total: total, done: true, error: e.message },
          expires_in: 1.hour
        )
      end
    end

    render json: { job_id: job_id }
  end

  def export_status
    job_id = params[:job_id].to_s
    data = Rails.cache.read(export_progress_key(job_id)) || { progress: 0, done: false }
    render json: data
  end

  def export_download
    job_id = params[:job_id].to_s
    data = Rails.cache.read(export_progress_key(job_id))
    if data&.dig(:done) && data[:file].present? && File.exist?(data[:file])
      send_file data[:file], filename: "dpe_export_#{Time.current.strftime("%Y%m%d_%H%M%S")}.csv"
    else
      head :not_found
    end
  end

  def company
    address = params[:address].to_s.strip
    if address.empty?
      render json: { error: "Adresse manquante." }, status: :unprocessable_entity
      return
    end

    uri = URI("https://recherche-entreprises.api.gouv.fr/search")
    uri.query = URI.encode_www_form(q: address, page: 1, per_page: 1)
    response = Net::HTTP.get(uri)
    data = JSON.parse(response)
    result = Array(data["results"]).first || {}

    name = result["nom_complet"] || result["denomination"] || result["raison_sociale"] ||
           result["nom_raison_sociale"] || result["nom"] || result["sigle"] || "Entreprise inconnue"

    naf_code = result["activite_principale"] || result["code_naf"] || result["naf"]
    naf_label = result["libelle_activite_principale"] || result["libelle_naf"] || result["activite_principale_libelle"]
    naf_label = naf_label_from_code(naf_code) if naf_label.blank? && naf_code.present?

    website = result["site_internet"] || result["site_web"] || result["site"]
    lookup_note = nil
    if website.blank?
      website = search_company_website(name, address)
      lookup_note = "Recherche web indisponible (aucun résultat trouvé)" if website.blank?
    end

    status = result["etat_administratif"] ||
             result["etat_administratif_etablissement"] ||
             result.dig("etablissement", "etat_administratif") ||
             result.dig("unite_legale", "etat_administratif")

    render json: {
      name: name,
      naf_code: naf_code,
      naf_label: naf_label,
      website: website,
      lookup_note: lookup_note,
      status: status
    }
  rescue StandardError
    render json: { error: "Impossible de récupérer le nom de l'entreprise." }, status: :bad_gateway
  end

  private

  def export_progress_key(job_id)
    "export_progress_v1:#{job_id}"
  end

  def top_exceeders_for_scope(scope, thresholds, avg_seuil, naf_memo)
    top = []

    scope.find_each(batch_size: 1000) do |dpe|
      # Skip public administration: not meaningful for "entreprise" ranking.
      naf_label = dpe.naf_label.to_s.downcase
      naf_code = dpe.naf_code.to_s.upcase.gsub(/[^0-9A-Z]/, "")
      next if naf_label.include?("administration publique") || naf_code.start_with?("84")

      conso = dpe.conso_ef_kwh_m2_an
      next if conso.blank?

      match = if dpe.naf_code.present?
        naf_memo[dpe.naf_code] ||= thresholds.resolve_for_naf(dpe.naf_code)
      end
      seuil_activite = match&.dig(:seuil_2030)

      seuil_reference =
        if avg_seuil.present? && seuil_activite.present?
          [avg_seuil.to_f, seuil_activite.to_f].max
        else
          (seuil_activite.presence || avg_seuil)
        end
      next if seuil_reference.blank?

      delta = conso.to_f - seuil_reference.to_f
      next unless delta.positive?

      entry = {
        dpe: dpe,
        conso: conso.to_f,
        seuil_reference: seuil_reference.to_f,
        delta: delta
      }

      if top.length < TOP_LIMIT
        top << entry
        top.sort_by! { |e| e[:delta] }
        next
      end

      next unless delta > top.first[:delta]

      top[0] = entry
      top.sort_by! { |e| e[:delta] }
    end

    top.sort_by { |e| -e[:delta] }
  end

  def company_info_cached(address, memo)
    key = address.to_s.strip.downcase
    return { name: nil, status: nil } if key.empty?
    return memo[key] if memo.key?(key)

    cache_key = "company_info_v1:#{Digest::SHA256.hexdigest(key)}"
    cached = Rails.cache.read(cache_key)
    if cached.present?
      memo[key] = cached
      return cached
    end

    info = fetch_company_info(address)
    Rails.cache.write(cache_key, info, expires_in: 7.days) if info.present?
    memo[key] = info
    info
  end

  def fetch_company_info(address)
    uri = URI("https://recherche-entreprises.api.gouv.fr/search")
    uri.query = URI.encode_www_form(q: address, page: 1, per_page: 1)
    response = Net::HTTP.get(uri)
    data = JSON.parse(response)
    result = Array(data["results"]).first || {}

    name = result["nom_complet"] || result["denomination"] || result["raison_sociale"] ||
           result["nom_raison_sociale"] || result["nom"] || result["sigle"]

    status = result["etat_administratif"] ||
             result["etat_administratif_etablissement"] ||
             result.dig("etablissement", "etat_administratif") ||
             result.dig("unite_legale", "etat_administratif")

    { name: name, status: status }
  rescue StandardError
    { name: nil, status: nil }
  end

  def naf_label_from_code(code)
    return nil if code.blank?

    labels = Rails.cache.read("naf_labels_v3")
    if labels.blank?
      labels = load_naf_labels
      Rails.cache.write("naf_labels_v3", labels, expires_in: 30.days) if labels.present?
    end

    labels[normalize_naf_code(code)]
  end

  def load_naf_labels
    csv_path = Rails.root.join("db", "data", "code_naf.csv")
    return {} unless File.exist?(csv_path)

    CSV.foreach(csv_path, headers: true) do |row|
      @naf_labels ||= {}
      code = row["code_naf"] || row["code"]
      label = row["libelle_naf"] || row["libelle"]
      next if code.blank? || label.blank?

      @naf_labels[normalize_naf_code(code)] = label
    end

    @naf_labels || {}
  rescue StandardError
    {}
  ensure
    @naf_labels = nil
  end

  def normalize_naf_code(code)
    code.to_s.upcase.gsub(/[^0-9A-Z]/, "")
  end

  def translate_status(status)
    value = status.to_s.upcase
    return "Active" if value == "A"
    return "Cessée" if value == "C"
    return "Fermée" if value == "F"
    return value
  end

  def search_company_website(name, address)
    query = [name, address, "mappy"].compact.join(" ")
    return nil if query.blank?

    uri = URI("https://html.duckduckgo.com/html/")
    uri.query = URI.encode_www_form(q: query)
    Rails.logger.info("[company_search] query=#{query.inspect} url=#{uri}")

    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = true
    request = Net::HTTP::Get.new(uri.request_uri)
    request["User-Agent"] = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
    request["Accept"] = "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8"
    request["Accept-Language"] = "fr-FR,fr;q=0.9,en;q=0.8"

    response = http.request(request).body.to_s
    Rails.logger.info("[company_search] response_size=#{response.bytesize}")

    links = response.scan(/result__a[^>]*href=\"([^\"]+)\"/i).flatten
    Rails.logger.info("[company_search] links_found=#{links.size}")
    urls = links.map { |href| extract_duckduckgo_url(href) }.compact
    Rails.logger.info("[company_search] urls_extracted=#{urls.size}")
    pick_first_website(urls)
  rescue StandardError
    Rails.logger.warn("[company_search] failed: #{$!.class} #{$!.message}")
    nil
  end

  def extract_duckduckgo_url(href)
    return nil if href.blank?
    return href if href.start_with?("http")

    # DuckDuckGo uses /l/?uddg=<encoded>
    if href.include?("uddg=")
      params = URI.decode_www_form(URI.parse(href).query || "")
      uddg = params.assoc("uddg")&.last
      return uddg if uddg&.start_with?("http")
    end

    nil
  rescue StandardError
    nil
  end

  def pick_first_website(urls)
    return nil if urls.empty?

    blocked = [
      "duckduckgo.com",
      "google.com",
      "maps.google",
      "kompass.com",
      "fr.kompass.com",
      "kompass.fr",
      "pagesjaunes.fr",
      "facebook.com",
      "linkedin.com",
      "instagram.com",
      "youtube.com",
      "wikipedia.org",
      "societe.com",
      "pappers.fr",
      "infogreffe.fr",
      "bodacc.fr",
      "insee.fr",
      "annuaire",
      "twitter.com",
      "x.com"
    ]

    mappy = urls.find { |url| URI.parse(url).host.to_s.downcase.include?("mappy") }
    return mappy if mappy

    urls.find do |url|
      host = URI.parse(url).host.to_s.downcase
      blocked.none? { |b| host.include?(b) }
    end || urls.first
  rescue StandardError
    urls.first
  end

end
