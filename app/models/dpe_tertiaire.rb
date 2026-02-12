# frozen_string_literal: true

class DpeTertiaire < ApplicationRecord
  def conso_ef_kwh_m2_an
    surface = parse_number(surface_utile)
    return nil if surface.nil? || surface <= 0

    total = [
      conso_ef_energie_n1,
      conso_ef_energie_n2,
      conso_ef_energie_n3
    ].filter_map { |v| parse_number(v) }.sum
    return nil if total <= 0

    total / surface
  end

  private

  def parse_number(value)
    return nil if value.blank?

    str = value.to_s
    str = str.tr("\u202f", " ")
    str = str.gsub(/\s+/, "")
    str = str.tr(",", ".")
    Float(str)
  rescue ArgumentError, TypeError
    nil
  end
end
