# frozen_string_literal: true

class Views::Waf::Test < Views::Base
  def initialize(rule:, servers:, my_ip:)
    @rule = rule
    @servers = servers
    @my_ip = my_ip
  end

  def view_template
    turbo_frame_tag(WafRulesController::TEST_FRAME) do
      render Components::Waf::TestResult.new(rule: @rule, servers: @servers, my_ip: @my_ip)
    end
  end
end
