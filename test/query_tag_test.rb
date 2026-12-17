# frozen_string_literal: true

require "fileutils"
require "minitest/autorun"
require "liquid"
require "tmpdir"
require_relative "../lib/database"
require_relative "../lib/lng/extensions"

class QueryTagTest < Minitest::Test
  ENV_KEYS = %w[THEME THEME_ROOT RACK_ENV].freeze

  def setup
    @env = ENV_KEYS.to_h { |key| [ key, ENV[key] ] }
    @directory = Dir.mktmpdir
    Dir.mkdir(File.join(@directory, "query-test"))
    ENV.update("THEME" => "query-test", "THEME_ROOT" => @directory, "RACK_ENV" => "production")
    Database.reset!
    @sqlite = Database.connection
    @environment = Liquid::Environment.build { |env| env.register_tag("query", Extensions::QueryTag) }

    insert("posts", "published", published: true)
    insert("posts", "draft-a", published: false)
    insert("posts", "draft-b", published: false)
    insert("posts", "draft-c", published: false, topic: "other")
    insert("pages", "unrelated", published: false)
  end

  def teardown
    @sqlite&.disconnect
    Database.reset!
    ENV.update(@env)
    FileUtils.remove_entry(@directory) if @directory
  end

  def test_omitted_or_true_publication_filter_only_renders_published_entries
    assert_equal "published|1|1", render_query
    assert_equal "published|1|1", render_query("published: true")
  end

  def test_false_literal_and_variable_only_render_drafts
    assert_equal "draft-a,draft-b,draft-c|3|1", render_query("published: false")
    assert_equal "draft-a,draft-b,draft-c|3|1", render_query("published: flag", "flag" => false)
  end

  def test_only_matching_drafts_count_toward_pagination
    options = "published: false, filter: { fields: [{ path: 'topic', op: 'eq', value: 'news' }] }, per_page: 1, page: 2"
    assert_equal "draft-b|2|2", render_query(options)
  end

  def test_database_callers_can_still_request_all_statuses
    published = Database.query_entries("posts")[:items]
    result = Database.query_entries("posts", published_only: false, order_by: :handle, order_dir: :asc)

    assert_equal [ "published" ], published.map { |entry| entry["handle"] }
    assert_equal %w[draft-a draft-b draft-c published], result[:items].map { |entry| entry["handle"] }
  end

  private

  def insert(collection, handle, published:, topic: "news")
    @sqlite[:entries].insert(collection_handle: collection, handle: handle, title: handle,
      published: published, data: JSON.generate(topic: topic))
  end

  def render_query(options = nil, variables = {})
    markup = [ "collection: 'posts'", "order_by: 'handle'", "order_dir: 'asc'", options ].compact.join(", ")
    source = "{% query #{markup} %}" \
      "{% for entry in query.entries %}{{ entry.handle }}{% unless forloop.last %},{% endunless %}{% endfor %}" \
      "|{{ query.total }}|{{ query.pagination.total_pages }}{% endquery %}"
    Liquid::Template.parse(source, environment: @environment).render!(variables)
  end
end
