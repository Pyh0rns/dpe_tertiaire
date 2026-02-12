class AddNormalizedAddressSimple < ActiveRecord::Migration[8.0]
  def change
    add_column :dpe_tertiaires, :normalized_address_simple, :string
    add_column :dvf_tertiaires, :normalized_address_simple, :string
    add_index :dpe_tertiaires, :normalized_address_simple
    add_index :dvf_tertiaires, :normalized_address_simple
  end
end
