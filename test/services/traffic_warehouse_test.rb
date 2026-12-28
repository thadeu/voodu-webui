# frozen_string_literal: true

require "test_helper"

class TrafficWarehouseTest < ActiveSupport::TestCase
  test "the totals refuse a filter they cannot answer" do
    error = assert_raises(TrafficWarehouse::UnsupportedFilter) do
      TrafficWarehouse.new(server_ids: [1], from: 1.day.ago, to: Time.current, filters: {path: "/x"}, hourly: true)
    end

    assert_match "path", error.message
  end

  # The screen asks a dozen questions of the same week. If the planner stops
  # using the index that carries every column, SQLite goes back to parsing the
  # JSON of each row, and the page goes from fast to slow with no test failing.
  test "every list is answered with the index that carries its column" do
    columns = TrafficRequest.connection.indexes("traffic_requests").find { |index| index.name == "idx_traffic_requests_filter" }.columns

    TrafficWarehouse::DIMENSIONS.excluding(:response).each do |dimension|
      plan = TrafficRequest.where(server_id: [1], ts_epoch: 0...10, host: "a", country: "BR").group(dimension)
        .select(dimension, "COUNT(*)").explain.inspect

      assert_match "idx_traffic_requests_filter", plan, dimension.to_s
      assert_includes columns, dimension.to_s
    end
  end

  test "what the firewall caught is found by its own index, and passed requests without reading them" do
    plans = %w[block passed].to_h do |result|
      warehouse = TrafficWarehouse.new(server_ids: [1], from: 0, to: 10, filters: {waf: result})

      [result, warehouse.send(:rows).select("COUNT(*)").explain.inspect]
    end

    assert_match "idx_traffic_requests_waf", plans["block"]
    assert_match(/idx_traffic_requests_filter.*idx_traffic_requests_waf/m, plans["passed"])
  end
end
