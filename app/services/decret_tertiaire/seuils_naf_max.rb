# frozen_string_literal: true

require "json"

module DecretTertiaire
  # Simplified thresholds lookup: for a given NAF, return the maximum threshold
  # (H1a / altitude <400m) among all activities that reference the NAF token.
  #
  # Data source: data/seuils_naf_max_h1a_lt400.json
  class SeuilsNafMax
    DEFAULT_ZONE = "H1a"
    DEFAULT_ALTITUDE = "<400m"

    def initialize(data: nil)
      @data = data || self.class.load_data
    end

    def zone_climatique
      @data.dig("metadata", "zone_climatique").presence || DEFAULT_ZONE
    end

    def altitude
      @data.dig("metadata", "altitude").presence || DEFAULT_ALTITUDE
    end

    # Returns a hash with {seuil_2030, match_type, token, source_*} or nil.
    def resolve_for_naf(naf_code)
      naf = normalize_naf_code(naf_code)
      return nil if naf.blank?

      if (entry = @data.dig("naf_codes", naf)).present?
        return build_result(entry, match_type: "code", token: naf)
      end

      if naf.length >= 4
        prefix = naf[0, 4]
        if (entry = @data.dig("naf_prefixes", prefix)).present?
          return build_result(entry, match_type: "prefix", token: prefix)
        end
      end

      if naf.length >= 2
        division = naf[0, 2]
        if (entry = @data.dig("naf_divisions", division)).present?
          return build_result(entry, match_type: "division", token: division)
        end
      end

      nil
    end

    private

    def self.load_data
      path = Rails.root.join("data", "seuils_naf_max_h1a_lt400.json")
      JSON.parse(path.read)
    rescue StandardError
      { "metadata" => {}, "naf_codes" => {}, "naf_prefixes" => {}, "naf_divisions" => {} }
    end

    def normalize_naf_code(code)
      code.to_s.upcase.gsub(/[^0-9A-Z]/, "").presence
    end

    def build_result(entry, match_type:, token:)
      {
        seuil_2030: entry["seuil_2030"],
        match_type: match_type,
        token: token,
        zone_climatique: zone_climatique,
        altitude: altitude,
        source_cle_activite: entry["source_cle_activite"],
        source_categorie_activite: entry["source_categorie_activite"],
        source_sous_categorie: entry["source_sous_categorie"]
      }
    end
  end
end

