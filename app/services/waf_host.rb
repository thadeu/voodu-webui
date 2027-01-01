# frozen_string_literal: true

# WafHost — the name of a site in a rule: "api.example.com", or the wildcard
# "*.example.com".
#
# A wildcard is the domain itself and everything under it, however deep, so one
# rule covers example.com, api.example.com and api.sandbox.example.com. The
# server reads it in the same way (hostPattern in voodu-caddy).
module WafHost
  PREFIX = "*."

  # "com.br" and "co.uk": everybody's, so nobody wants a rule for it.
  SHARED_SUFFIX = /\A[a-z]{2,3}\.[a-z]{2}\z/

  ADDRESS = /\A[\d.]+\z|:/

  module_function

  def wildcard?(name) = name.start_with?(PREFIX)

  def valid?(name) = text?(name.delete_prefix(PREFIX))

  # A piece of a host. None of these is ever in one, and the server reads { as
  # something else.
  def text?(text) = text.present? && text.bytesize <= 253 && !text.match?(%r{[*{}/\\[:space:]]})

  def match?(name, host)
    base = name.downcase.delete_prefix(PREFIX)
    host = host.downcase

    host == base || (wildcard?(name) && host.end_with?(".#{base}"))
  end

  # {"*.example.com" => 4}: the domains that two or more of these hosts share.
  def wildcards(hosts)
    bases = hosts.grep_v(ADDRESS).flat_map { |host| domains(host.downcase) }

    bases.tally.select { |_, count| count > 1 }.sort.to_h { |base, count| ["#{PREFIX}#{base}", count] }
  end

  # "a.b.test" is under a.b.test and b.test.
  def domains(host)
    labels = host.split(".")

    (0..labels.size - 2).map { |index| labels.drop(index).join(".") }.grep_v(SHARED_SUFFIX)
  end
end
