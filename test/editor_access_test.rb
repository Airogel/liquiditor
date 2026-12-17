# frozen_string_literal: true

require "minitest/autorun"
require_relative "../lib/editor_access"

class EditorAccessTest < Minitest::Test
  HOST = "tenant.creator.airogelcms.com"
  ORIGIN = "https://#{HOST}"

  def setup
    @app = ->(_env) { [ 200, {}, [ "editor" ] ] }
    @request = Rack::MockRequest.new(EditorAccess.new(@app, key: "synthetic"))
    @grant = EditorGrant.new("synthetic", HOST)
    @headers = { "HTTP_HOST" => HOST, "HTTP_ORIGIN" => ORIGIN }
  end

  def test_denies_remote_handlers_and_keeps_health_check_inert
    assert_equal 403, @request.post("/api/uploads", @headers).status
    assert_equal 403, @request.get("/api/pi/stream", @headers).status
    assert_equal 403, @request.get("/assets/app.js", @headers).status
    assert_equal 200, @request.get("/").status
    refute_equal "editor", @request.get("/", @headers).body
    warm = Rack::MockRequest.new(EditorAccess.new(@app, key: ""))
    assert_equal 403, warm.get("/_creator", @headers).status
    assert_equal 403, warm.post("/api/pi/prompt", @headers).status
  end

  def test_local_access_requires_loopback_peer_and_host
    local = { "HTTP_HOST" => "localhost:4567", "REMOTE_ADDR" => "127.0.0.1" }
    assert_equal "editor", @request.get("/", local).body
    assert_equal 403, @request.get("/api/pi/sessions", local.merge("HTTP_HOST" => "example.test")).status
    assert_equal 403, @request.get("/api/pi/sessions", local.merge("REMOTE_ADDR" => "192.0.2.1")).status
    assert_equal 403, @request.post("/api/uploads", local.merge("HTTP_ORIGIN" => "https://example.test")).status
  end

  def test_proofs_are_scoped_to_instance_host_purpose_and_expiry
    expires = Time.now.to_i + 60
    [
      EditorGrant.new("other", HOST).issue("launch", expires),
      EditorGrant.new("synthetic", "other.creator.airogelcms.com").issue("launch", expires),
      @grant.issue("launch", Time.now.to_i - 1),
      @grant.issue("session", expires),
      "malformed"
    ].each do |proof|
      assert_equal 403, exchange(proof).status
    end
  end

  def test_issued_cookie_authorizes_only_editor_and_rejects_cross_origin_writes
    proof = @grant.issue("launch", Time.now.to_i + 60)
    assert_equal 403, @request.get("/api/pi/sessions", @headers.merge("HTTP_COOKIE" => "__Host-creator=#{proof}")).status
    response = exchange(proof)
    assert_equal 204, response.status
    cookie = response["set-cookie"]
    assert_match(/secure/i, cookie)
    assert_match(/httponly/i, cookie)
    assert_match(/samesite=strict/i, cookie)
    refute_includes cookie, "synthetic"
    authenticated = @headers.merge("HTTP_COOKIE" => cookie.split(";").first)
    assert_equal "editor", @request.post("/api/uploads", authenticated).body
    assert_equal 403, @request.post("/api/uploads", authenticated.merge("HTTP_ORIGIN" => "https://other.airogelcms.com")).status
  end

  private

  def exchange(proof)
    @request.post("/_creator", @headers.merge("HTTP_X_CREATOR_GRANT" => proof))
  end
end
