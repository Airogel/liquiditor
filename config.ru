# frozen_string_literal: true

require "./liquiditor"

require_relative "lib/editor_access"

use EditorAccess
run Sinatra::Application
