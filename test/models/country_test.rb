# frozen_string_literal: true

require "test_helper"

class CountryTest < ActiveSupport::TestCase
  test "a code has a name, and anything else is Unknown" do
    assert_equal "Brazil", Country.name_of("BR")
    assert_equal "Unknown", Country.name_of(nil)
    assert_equal "Unknown", Country.name_of("unknown")
  end

  # The map draws <use href="…#BR">: a code with no shape in the file is a
  # country that silently disappears.
  test "every mapped country has a shape in the file the page points to" do
    ids = Rails.root.join("public/world-110m.svg").read.scan(/ id="([A-Z]{2})"/).flatten.to_set

    assert_equal ids, Country::MAPPED
    assert Country::MAPPED.all? { |code| Country.known?(code) }
  end
end
