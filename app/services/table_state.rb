# frozen_string_literal: true

# TableState — what a table with a filter bar keeps in the URL: the search, the
# order, the rows of a page and the page.
#
# Whoever includes it has @params, the constants SORTS (column => [..., the
# direction of the first click]), DEFAULT_SORT and FIELDS of its search, and
# `total`. See TrafficLogs and WafRuleList.
module TableState
  ROWS = [10, 25, 50, 100].freeze
  MAX_SEARCH = 500
  PARAMS = %i[log_query sort rows page].freeze

  def search = @search ||= @params[:log_query].is_a?(String) ? @params[:log_query].strip.first(MAX_SEARCH) : ""

  def sort = @sort ||= sortable?(@params[:sort].to_s.delete_prefix("-")) ? @params[:sort].to_s : self.class::DEFAULT_SORT

  def sorted_by = sort.delete_prefix("-")

  def descending? = sort.start_with?("-")

  # The same column again turns it around.
  def next_sort(column)
    turned = descending? ? column : "-#{column}"

    (sorted_by == column) ? turned : "#{"-" if self.class::SORTS.fetch(column).last == :desc}#{column}"
  end

  def rows_per_page = ROWS.find { |rows| rows.to_s == @params[:rows].to_s } || ROWS.first

  def page = @params[:page].to_i.clamp(1, total_pages)

  def total_pages = [(total / rows_per_page.to_f).ceil, 1].max

  # Only what is not the default. The page is left out unless it is given: a new
  # search or order starts at the first one.
  def query(**changes)
    state = {log_query: search, sort: sort, rows: rows_per_page, **changes}
    state.delete(:sort) if state[:sort] == self.class::DEFAULT_SORT
    state.delete(:rows) if state[:rows] == ROWS.first

    state.compact_blank
  end

  # The search without one of its terms.
  def without(term) = terms.reject { |other| other.equal?(term) }.map(&:text).join(" ")

  private

  def sortable?(column) = self.class::SORTS.key?(column)
end
