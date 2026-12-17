# frozen_string_literal: true

require "openssl"

# Both the dashboard and its assigned VM have the per-instance API key.
# Only purpose-specific proofs, never that key, cross the browser boundary.
class EditorGrant
  def initialize(key, host)
    raise ArgumentError if key.to_s.empty? || host.to_s.empty?

    @key = key
    @host = host
  end

  def issue(purpose, expires)
    payload = "creator:v1:#{@host}:#{purpose}:#{expires}"
    "#{expires}.#{OpenSSL::HMAC.hexdigest("SHA256", @key, payload)}"
  end

  def valid?(value, purpose)
    match = /\A(\d{1,12})\.[0-9a-f]{64}\z/.match(value)
    return false unless match && match[1].to_i > Time.now.to_i

    OpenSSL.fixed_length_secure_compare(issue(purpose, match[1]), value)
  end
end
