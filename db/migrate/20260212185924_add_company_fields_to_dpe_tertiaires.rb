class AddCompanyFieldsToDpeTertiaires < ActiveRecord::Migration[8.0]
  def change
    add_column :dpe_tertiaires, :nom_entreprise, :string
    add_column :dpe_tertiaires, :naf_code, :string
    add_column :dpe_tertiaires, :naf_label, :string
  end
end
