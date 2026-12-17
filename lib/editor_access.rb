# frozen_string_literal: true

require "rack"
require_relative "editor_grant"

class EditorAccess
  COOKIE = "__Host-creator"
  SESSION_SECONDS = 7200
  FRAME_POLICY = "frame-ancestors https://app.airogelcms.com https://app.airogeledit.com https://app.airogelcms.test"
  # A fragment keeps the short-lived proof out of request URLs and access logs.
  ENTRY = <<~HTML
    <!doctype html>
    <meta charset="utf-8">
    <title>Creator Mode</title>
    <p>Opening editor…</p>
    <script>
      const proof = location.hash.slice(1)
      history.replaceState(null, "", location.pathname)
      fetch("/_creator", {method: "POST", headers: {"X-Creator-Grant": proof}})
        .then(response => {
          if (!response.ok) throw new Error()
          location.replace("/")
        })
        .catch(() => document.querySelector("p").textContent = "Reopen Creator Mode from the dashboard.")
    </script>
  HTML

  def initialize(app, key: ENV["AIROGEL_API_KEY"])
    @app = app
    @key = key
  end

  def call(env)
    request = Rack::Request.new(env)
    host = env["HTTP_HOST"].to_s
    local = %w[127.0.0.1 ::1].include?(env["REMOTE_ADDR"]) && host.match?(/\A(?:localhost|127\.0\.0\.1|\[::1\])(?::\d+)?\z/)
    origin = local ? "http://#{host}" : "https://#{host}"
    return denied unless request.get? || request.head? || env["HTTP_ORIGIN"] == origin
    return @app.call(env) if local

    if !@key.to_s.empty? && host.match?(/\A[a-zA-Z0-9_-]+\.creator\.airogelcms\.com\z/)
      grant = EditorGrant.new(@key, host)
      if request.path_info == "/_creator"
        return [ 200, headers.merge("content-type" => "text/html"), [ ENTRY ] ] if request.get?
        return session_response(grant) if request.post? && grant.valid?(env["HTTP_X_CREATOR_GRANT"], "launch")
        return denied
      end

      if grant.valid?(request.cookies[COOKIE], "session")
        status, response_headers, body = @app.call(env)
        response_headers["content-security-policy"] = FRAME_POLICY
        return [ status, response_headers, body ]
      end
    end

    # Existing ALB health checks use GET /, including on unclaimed warm instances.
    return [ 200, headers, [ "Open Creator Mode from the dashboard." ] ] if request.get? && request.path_info == "/"

    denied
  end

  private

  def headers
    { "cache-control" => "no-store", "content-security-policy" => FRAME_POLICY, "content-type" => "text/plain" }
  end

  def denied
    [ 403, headers, [ "Forbidden" ] ]
  end

  def session_response(grant)
    cookie = Rack::Utils.set_cookie_header(COOKIE,
      value: grant.issue("session", Time.now.to_i + SESSION_SECONDS),
      secure: true, httponly: true, same_site: :strict, path: "/", max_age: SESSION_SECONDS)
    [ 204, { "set-cookie" => cookie, "cache-control" => "no-store" }, [] ]
  end
end
