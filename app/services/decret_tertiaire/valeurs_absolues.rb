# frozen_string_literal: true

require "json"

module DecretTertiaire
  class ValeursAbsolues
    DEFAULT_ZONE = "H1a"
    DEFAULT_ALTITUDE = "<400m"
    ANY_BUREAUX_FALLBACK_KEY = "bureaux_service_public_banque__bureaux_bureaux_standards_cloi_sonnes_attribues"

    def self.default
      @default ||= new
    end

    def initialize(zone: DEFAULT_ZONE, altitude: DEFAULT_ALTITUDE, data: nil)
      @zone = zone
      @altitude = altitude
      @data = data || self.class.load_data
    end

    # Returns a hash with threshold + match details, or nil if it can't be resolved.
    # NOTE: NAF mapping is indicative only (as per the annex).
    def resolve_for_naf(naf_code)
      naf = normalize_naf_code(naf_code)
      return nil if naf.blank?

      match = best_match_for_naf(naf)
      return nil if match.blank?

      entry = match.fetch(:entry)
      threshold_row = pick_threshold_row(entry)
      return nil if threshold_row.blank?

      {
        cle_activite: match[:cle_activite],
        categorie_activite: entry["categorie_activite"],
        sous_categorie: entry["sous_categorie"],
        match_type: match[:match_type],
        score: match[:score],
        zone_climatique: threshold_row["zone_climatique"],
        altitude: threshold_row["altitude"],
        seuil_2030: threshold_row["seuil_2030"],
        cvc: threshold_row["cvc"],
        use_etalon: threshold_row["use_etalon"]
      }
    end

    def average_threshold_2030
      @average_threshold_2030 ||= begin
        values = []

        @data.each_value do |entry|
          row = Array(entry["seuils_2030"]).find { |r| r["zone_climatique"] == @zone && r["altitude"] == @altitude }
          next if row.blank?

          value = row["seuil_2030"].to_f
          next if value <= 0

          values << value
        end

        values.empty? ? nil : (values.sum / values.length)
      end
    end

    private

    def self.load_data
      path = Rails.root.join("data", "seuils_valeurs_absolues.json")
      JSON.parse(path.read).fetch("seuils", {})
    rescue StandardError
      {}
    end

    def normalize_naf_code(code)
      code.to_s.upcase.gsub(/[^0-9A-Z]/, "").presence
    end

    def valeur_par_defaut?(entry)
      slug = I18n.transliterate((entry["sous_categorie"] || "").to_s).downcase
      slug = slug.tr("’'", "  ")
      slug = slug.gsub(/[^a-z0-9]+/, "_")
      # The PDF->CSV export can split words (e.g. "Va leur par défaut").
      slug.delete("_").include?("valeurpardefaut")
    end

    def best_match_for_naf(naf)
      candidates = []

      @data.each do |cle, entry|
        score, match_type = score_entry(entry, naf)
        next if score <= 0

        candidates << {
          cle_activite: cle,
          entry: entry,
          score: score,
          match_type: match_type,
          valeur_par_defaut: valeur_par_defaut?(entry)
        }
      end

      candidates.sort_by! do |c|
        [
          -c[:score].to_f,
          c[:valeur_par_defaut] ? 0 : 1,
          c[:cle_activite].to_s
        ]
      end

      pick_best_candidate(candidates)
    end

    def pick_best_candidate(candidates)
      best = candidates.first
      return best if best.blank?

      # When the annex says "toutes divisions NAF" (naf_any=true), the NAF code alone
      # doesn't let us pick a precise sous-categorie. In practice, "valeur par défaut"
      # can be overly strict for a "bureaux générique" interpretation, so we default
      # to the "Bureaux standards" sous-categorie when we're in the bureaux family.
      return best unless best[:match_type] == "any"

      categorie = best.dig(:entry, "categorie_activite").to_s.downcase
      return best unless categorie.include?("bureaux")

      fallback =
        candidates.find { |c| c[:cle_activite] == ANY_BUREAUX_FALLBACK_KEY } ||
        candidates.find { |c| c[:cle_activite].to_s.include?("bureaux_standards") }

      fallback || best
    end

    def score_entry(entry, naf)
      naf_codes = Array(entry["naf_codes"])
      naf_prefixes = Array(entry["naf_prefixes"])
      naf_divisions = Array(entry["naf_divisions"])

      return [3.0, "code"] if naf_codes.include?(naf)
      return [2.0, "prefix"] if naf.length >= 4 && naf_prefixes.include?(naf[0, 4])
      return [1.0, "division"] if naf.length >= 2 && naf_divisions.include?(naf[0, 2])
      return [0.5, "any"] if entry["naf_any"]

      [0.0, "none"]
    end

    def pick_threshold_row(entry)
      rows = Array(entry["seuils_2030"])
      return nil if rows.empty?

      # Prefer the requested zone/altitude, but fall back to the first row
      # (e.g. USE-only entries).
      rows.find { |r| r["zone_climatique"] == @zone && r["altitude"] == @altitude } || rows.first
    end
  end
end
