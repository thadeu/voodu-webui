# frozen_string_literal: true

# WafRulesController — writes the rules of Traffic WAF. The primary button saves
# a rule that only records; blocking right away is the second one.
class WafRulesController < ApplicationController
  include WafEditing

  TEST_FRAME = "waf-test"

  authorize :manage_waf

  before_action :set_rule, only: [:edit, :update, :destroy, :toggle, :enforce, :try_out, :move]

  def new
    filters = %i[host path ip country browser].index_with { |name| params[name].is_a?(String) ? params[name] : nil }

    render_form WafRuleForm.from_filters(current_org, waf_servers, filters)
  end

  def edit = render_form(WafRuleForm.new(@rule, waf_servers))

  def create
    return redirect_to(waf_path, alert: "An org can have #{WafRule::MAX_PER_ORG} rules. Delete one first.") if full?

    save WafRuleForm.new(WafRule.new(org: current_org), waf_servers)
  end

  def update = save(WafRuleForm.new(@rule, waf_servers))

  def destroy
    @rule.destroy!

    apply_waf
    back_to_waf notice: "#{@rule.name} was deleted."
  end

  def toggle
    @rule.update!(enabled: params[:enabled] == "1")

    apply_waf
    back_to_waf block: block_of(@rule)
  end

  def enforce
    @rule.enforce!

    apply_waf
    back_to_waf notice: "#{@rule.name} is working for real now."
  end

  def try_out
    @rule.try_out!

    apply_waf
    back_to_waf notice: "#{@rule.name} only records now."
  end

  # Swaps with the neighbour: the order decides which rule is heard first.
  def move
    rules = current_org.waf_rules.reject(&:protection)
    index = rules.index(@rule)
    other = index + ((params[:to] == "up") ? -1 : 1)

    if other.between?(0, rules.size - 1)
      rules[index], rules[other] = rules[other], rules[index]
      WafRule.transaction { rules.each_with_index { |rule, position| rule.update!(position: position) } }
      apply_waf
    end

    back_to_waf block: "rules"
  end

  # The rule as it is typed right now, on the requests of the last 24 hours.
  # Nothing is saved.
  def test
    form = WafRuleForm.new(WafRule.new(org: current_org), waf_servers).assign(params)

    render Views::Waf::Test.new(rule: form.rule, servers: waf_servers, my_ip: request.remote_ip), layout: false
  end

  private

  def set_rule = @rule = current_org.waf_rules.find(params[:id])

  def full? = current_org.waf_rules.count >= WafRule::MAX_PER_ORG

  def block_of(rule) = rule.protection ? "protections" : "rules"

  def save(form)
    form.assign(params)
    return render_form(form, status: :unprocessable_entity) unless form.save(trial: params[:save] != "now")

    apply_waf
    back_to_waf notice: form.rule.trial? ? "#{form.rule.name} is recording. Decide in 24 hours." : "#{form.rule.name} was saved."
  end

  def render_form(form, status: :ok)
    render Views::Waf::RuleForm.new(**dashboard_context, form: form), status: status
  end
end
