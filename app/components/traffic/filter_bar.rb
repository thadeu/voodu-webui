# frozen_string_literal: true

# Components::Traffic::FilterBar — the selects (a block of their own: their
# options are a query), and a chip for every filter that came from a click.
class Components::Traffic::FilterBar < Components::Base
  def initialize(data:)
    @data = data
  end

  def view_template
    div(class: "flex flex-col vmd:flex-row vmd:flex-wrap vmd:items-center gap-2") do
      render Components::Traffic::Block.new(name: "filters", data: @data)
      chips
      clear if @data.filtered?
      create_rule if allowed?(:manage_waf) && rule_filters.any?
    end

    set_aside if @data.inactive_filters.any?
  end

  private

  def chips
    clicked = @data.filters.except(*Components::Traffic::FilterSelects::NAMES)
    return if clicked.empty?

    div(class: "flex flex-wrap gap-2") do
      clicked.each { |dimension, value| chip(dimension, value) }
    end
  end

  def chip(dimension, value)
    label = "#{TrafficPageData::FILTER_LABELS[dimension]}: #{@data.label_for(dimension, value)}"

    render Components::Traffic::Link.new(
      query: @data.toggle(dimension, value), "aria-label": "Remove filter #{label}",
      class: "inline-flex items-center gap-2 max-w-full px-2.5 h-9 text-[12px] no-underline " \
             "border border-voodu-accent-line bg-voodu-accent-dim text-voodu-accent-2"
    ) do
      span(class: "truncate") { label }
      render Icon::XMarkOutline.new(class: "w-3.5 h-3.5 shrink-0")
    end
  end

  def clear
    render Components::Traffic::Link.new(
      query: @data.query({}),
      class: "inline-flex items-center h-9 px-1 text-[12.5px] text-voodu-link hover:underline"
    ) { "Clear filters" }
  end

  # What a rule can say. A response or a system is a result, not a reason.
  def rule_filters
    filters = @data.filters.slice(:path, :ip, :country, :browser)
    filters = filters.except(:browser) if WafRuleForm.agent_word(filters[:browser]).nil?

    filters.any? ? filters.merge(@data.filters.slice(:host)) : {}
  end

  def create_rule
    a(
      href: new_waf_rule_path(params: rule_filters), data: {turbo_frame: "_top"},
      class: "inline-flex items-center justify-center gap-1.5 h-10 vmd:h-9 px-3 vmd:ml-auto text-[12.5px] no-underline " \
             "border border-voodu-border bg-voodu-surface text-voodu-text hover:bg-voodu-surface-2"
    ) do
      render Icon::ShieldCheckOutline.new(class: "w-3.5 h-3.5")
      plain "Create WAF rule"
    end
  end

  def set_aside
    names = @data.inactive_filters.map { |dimension, value|
      "#{TrafficPageData::FILTER_LABELS[dimension]} (#{@data.label_for(dimension, value)})"
    }

    render Components::UI::Callout.new(tone: :warning) do
      p(class: "m-0 text-[12.5px] leading-relaxed text-voodu-text-2 break-words") do
        "Not applied in this range: #{names.to_sentence}. Past #{@data.request_days} days only totals " \
          "by host, country and response are kept."
      end
    end
  end
end
