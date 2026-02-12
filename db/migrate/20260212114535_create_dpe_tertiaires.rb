class CreateDpeTertiaires < ActiveRecord::Migration[8.0]
  def change
    create_table :dpe_tertiaires do |t|
      t.string :numero_dpe
      t.string :date_derniere_modification_dpe
      t.string :date_visite_diagnostiqueur
      t.string :date_etablissement_dpe
      t.string :date_reception_dpe
      t.string :date_fin_validite_dpe
      t.string :numero_dpe_remplace
      t.string :numero_dpe_immeuble_associe
      t.string :id_rnb
      t.string :provenance_id_rnb
      t.string :numero_immatriculation_copropriete
      t.string :modele_dpe
      t.string :version_dpe
      t.string :methode_dpe
      t.string :categorie_erp
      t.string :secteur_activite
      t.string :etiquette_dpe
      t.string :etiquette_ges
      t.string :annee_construction
      t.string :periode_construction
      t.string :surface_shon
      t.string :surface_utile
      t.string :nombre_occupant
      t.string :adresse_ban
      t.string :numero_voie_ban
      t.string :nom_rue_ban
      t.string :nom_commune_ban
      t.string :code_postal_ban
      t.string :code_insee_ban
      t.string :code_departement_ban
      t.string :code_region_ban
      t.string :identifiant_ban
      t.float :coordonnee_cartographique_x_ban
      t.float :coordonnee_cartographique_y_ban
      t.string :score_ban
      t.string :statut_geocodage
      t.string :adresse_brut
      t.string :adresse_complete_brut
      t.string :nom_commune_brut
      t.string :code_postal_brut
      t.string :numero_etage_appartement
      t.string :nom_residence
      t.string :complement_adresse_batiment
      t.string :complement_adresse_logement
      t.string :conso_kwhep_m2_an
      t.string :emission_ges_kg_co2_m2_an
      t.string :type_energie_principale_chauffage
      t.string :type_energie_n1
      t.string :type_usage_energie_n1
      t.string :conso_ep_energie_n1
      t.string :conso_ef_energie_n1
      t.string :frais_annuel_energie_n1
      t.string :annee_releve_conso_energie_n1
      t.string :type_energie_n2
      t.string :type_usage_energie_n2
      t.string :conso_ep_energie_n2
      t.string :conso_ef_energie_n2
      t.string :frais_annuel_energie_n2
      t.string :annee_releve_conso_energie_n2
      t.string :type_energie_n3
      t.string :type_usage_energie_n3
      t.string :conso_ep_energie_n3
      t.string :conso_ef_energie_n3
      t.string :frais_annuel_energie_n3
      t.string :annee_releve_conso_energie_n3
      t.timestamps
    end
    add_index :dpe_tertiaires, :etiquette_dpe
  end
end
