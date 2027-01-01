# frozen_string_literal: true

# Components::Waf::TestResult — what the rule being written would have done.
class Components::Waf::TestResult < Components::Base
  def initialize(rule:, servers:, my_ip:)
    @rule = rule
    @test = WafTest.new(rule, servers, my_ip: my_ip)
  end

  def view_template
    render Components::UI::SectionCard.new(title: "Test on the last 24 hours", pad: true) do
      problem ? hint(problem) : result
    end
  end

  private

  # A half-typed rule is not an error, it is a rule that is not ready to test.
  def problem
    return @problem if defined?(@problem)

    @rule.valid?
    @problem = [*@rule.errors[:when], *@rule.errors[:limit], *@rule.errors[:action], *@rule.errors[:hosts].map { |message| "hosts #{message}" }].first
    @problem = "Add a value, and the requests it matches show here." if @rule.conditions.empty? && @rule.action != "slow_down"
    @problem ||= "This one cannot be tested on past requests. Let it record for 24 hours." unless @test.possible?
    @problem
  end

  def hint(text) = p(class: "m-0 text-[12.5px] leading-relaxed text-voodu-muted break-words") { text.upcase_first }

  def result
    return hint("No server recorded a request in the last 24 hours, so there is nothing to test on.") if @test.total.zero?

    headline
    @test.warnings.each { |text| warning(text) }
    all_clear if @test.warnings.empty?
    breakdown if @test.matched.positive? && !@test.limit?
    approximate
  end

  def headline
    p(class: "m-0 text-[13px] text-voodu-text-2") do
      span(class: "mr-1.5 text-[28px] font-semibold leading-none tabular-nums text-voodu-text") { number(@test.matched) }
      plain "of #{number(@test.total)} requests #{@test.limit? ? "pass the limit" : "match"}"
    end

    p(class: "m-0 mt-1.5 text-[12.5px] text-voodu-muted") { "From #{number(@test.limited_visitors)} #{"visitor".pluralize(@test.limited_visitors)}" } if @test.limit?
  end

  def warning(text) = line(:ExclamationTriangleOutline, "text-voodu-amber", text)

  def all_clear = line(:CheckCircleOutline, "text-voodu-green", "None came from your address.")

  def line(icon, color, text)
    div(class: "flex items-start gap-2 mt-3 text-[12.5px] leading-relaxed text-voodu-text-2") do
      span(class: tokens("shrink-0 mt-0.5", color), "aria-hidden": "true") { render Icon.const_get(icon).new(class: "w-4 h-4") }
      span(class: "min-w-0 break-words") { text }
    end
  end

  def breakdown
    dl(class: "m-0 mt-3") do
      @test.countries.each do |code, count|
        div(class: "flex justify-between gap-3 py-1.5 border-t border-voodu-border text-[12.5px]") do
          dt(class: "text-voodu-text-2") { Country.name_of(code) }
          dd(class: "m-0 tabular-nums text-voodu-text") { number(count) }
        end
      end
    end

    ul(class: "m-0 mt-2 p-0 pt-2 list-none border-t border-voodu-border font-voodu-mono text-[12px] text-voodu-muted") do
      @test.paths.each_key { |path| li(class: "py-0.5 truncate") { path } }
    end
  end

  def approximate
    return if @rule.conditions.none? { |condition| condition.field.in?(%w[path browser]) }

    p(class: "m-0 mt-3 text-[11.5px] leading-relaxed text-voodu-muted") do
      "Ids in paths and the full name of a browser are not stored, so this can differ a little."
    end
  end

  def number(count) = ActiveSupport::NumberHelper.number_to_delimited(count)
end
