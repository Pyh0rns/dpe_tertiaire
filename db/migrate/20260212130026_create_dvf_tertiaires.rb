class CreateDvfTertiaires < ActiveRecord::Migration[8.0]
  def change
    create_table :dvf_tertiaires do |t|
      t.string :id_mutation
      t.string :date_mutation
      t.string :numero_disposition
      t.string :nature_mutation
      t.float :valeur_fonciere
      t.string :adresse_numero
      t.string :adresse_suffixe
      t.string :adresse_nom_voie
      t.string :adresse_code_voie
      t.string :code_postal
      t.string :code_commune
      t.string :nom_commune
      t.string :code_departement
      t.string :ancien_code_commune
      t.string :ancien_nom_commune
      t.string :id_parcelle
      t.string :ancien_id_parcelle
      t.string :numero_volume
      t.string :lot1_numero
      t.string :lot1_surface_carrez
      t.string :lot2_numero
      t.string :lot2_surface_carrez
      t.string :lot3_numero
      t.string :lot3_surface_carrez
      t.string :lot4_numero
      t.string :lot4_surface_carrez
      t.string :lot5_numero
      t.string :lot5_surface_carrez
      t.string :nombre_lots
      t.string :code_type_local
      t.string :type_local
      t.float :surface_reelle_bati
      t.string :nombre_pieces_principales
      t.string :code_nature_culture
      t.string :nature_culture
      t.string :code_nature_culture_speciale
      t.string :nature_culture_speciale
      t.float :surface_terrain
      t.float :longitude
      t.float :latitude
      t.string :raw_address
      t.string :normalized_address
      t.timestamps
    end
    add_index :dvf_tertiaires, :code_departement
    add_index :dvf_tertiaires, :normalized_address
  end
end
