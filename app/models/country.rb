# frozen_string_literal: true

# Country — the two-letter code a server sends, as a person reads it.
#
# The names are the ones browsers use (CLDR), kept in config/countries.json next
# to the list of codes that have a shape in public/world-110m.svg. Both files
# come from the same script run, so the map never asks for a shape it lacks.
class Country
  DATA = JSON.parse(Rails.root.join("config/countries.json").read).freeze
  NAMES = DATA.fetch("names").freeze
  MAPPED = DATA.fetch("mapped").to_set.freeze

  UNKNOWN = "Unknown"

  def self.name_of(code) = NAMES.fetch(code.to_s.upcase, UNKNOWN)

  def self.known?(code) = NAMES.key?(code.to_s)

  def self.mapped?(code) = MAPPED.include?(code.to_s)

  # Pairs for a select, in the order a person looks for them.
  def self.options = @options ||= NAMES.sort_by(&:last).freeze
end
