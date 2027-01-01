# frozen_string_literal: true

# WafRulesController — writes the rules of Traffic WAF. The primary button saves
# a rule that only records; blocking right away is the second one.
class WafRulesController < ApplicationController
  include WafEditing

  TEST_FRAME = "waf-test"

  authorize :manage_waf

  before_action :set_rule, only: [:edit, :update, :destroy, :toggle, :enforce, :try_out, :move]

  def new
    return set_up(params[:protection]) if params[:protection].present?

    filters = %i[host path ip country browser].index_with { |name| params[name].is_a?(String) ? params[name] : nil }

    render_form WafRuleForm.from_filters(current_org, waf_servers, filters)
  end

  def edit
    return redirect_to(waf_path) unless @rule.editable? || @rule.only_cloudflare?

    render_form WafRuleForm.new(@rule, waf_servers)
  end

  def create
    return redirect_to(waf_path, alert: "An org can have #{WafRule::MAX_PER_ORG} rules. Delete one first.") if full?

    save WafRuleForm.new(protection ? WafProtection.start(current_org, protection) : WafRule.new(org: current_org), waf_servers)
  end

  def update = save(WafRuleForm.new(@rule, waf_servers))

  def destroy
    @rule.destroy!

    apply_waf
    back_to_waf tab: tab_of(@rule), notice: "#{@rule.name} was deleted."
  end

  def toggle
    @rule.update!(enabled: params[:enabled] == "1")

    apply_waf
    back_to_waf tab: tab_of(@rule), frame: true
  end

  def enforce
    reason = WafCloudflareProof.new(@rule).missing if @rule.only_cloudflare?
    return back_to_waf(tab: tab_of(@rule), alert: reason) if reason

    @rule.enforce!

    apply_waf
    back_to_waf tab: tab_of(@rule), notice: "#{@rule.name} is working for real now."
  end

  def try_out
    @rule.try_out!

    apply_waf
    back_to_waf tab: tab_of(@rule), notice: "#{@rule.name} only records now."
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

    back_to_waf frame: true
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

  def tab_of(rule) = rule.protection ? "protections" : "rules"

  # A protection that has no rule yet. A second one would double the count.
  def protection
    key = WafProtection.find(params[:protection])&.key

    key if key && WafProtection.rule_for(current_org, key).nil?
  end

  def set_up(key)
    saved = WafProtection.rule_for(current_org, key)
    return redirect_to(edit_waf_rule_path(id: saved.id)) if saved
    return redirect_to(waf_path) if protection.nil?

    render_form WafRuleForm.new(WafProtection.start(current_org, key, servers: waf_servers), waf_servers)
  end

  def save(form)
    hosts_only = form.rule.only_cloudflare?
    hosts_only ? form.assign_hosts(params[:hosts]) : form.assign(params)

    return render_form(form, status: :unprocessable_entity) unless form.save(trial: hosts_only || params[:save] != "now")

    apply_waf
    back_to_waf tab: tab_of(form.rule), notice: form.rule.trial? ? "#{form.rule.name} is recording. Decide in 24 hours." : "#{form.rule.name} was saved."
  end

  def render_form(form, status: :ok)
    render Views::Waf::RuleForm.new(**dashboard_context, form: form), status: status
  end
end
