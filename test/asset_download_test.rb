# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require_relative "../airogel_cms_client"

class AssetDownloadTest < Minitest::Test
  class Client < AirogelCmsClient
    attr_accessor :assets
    attr_reader :requests

    def get_assets(_account_id)
      @requests = 0
      assets
    end

    def build_http(_uri)
      self
    end

    def request(_request)
      @requests += 1
      response = Net::HTTPOK.new("1.1", "200", "OK")
      def response.body = "picture"
      response
    end
  end

  def test_confines_downloads_before_fetching_bytes
    Dir.mktmpdir do |dir|
      root = File.join(dir, "assets")
      Dir.mkdir(root)
      File.symlink(dir, File.join(root, "link"))
      File.symlink(File.join(dir, "marker"), File.join(root, "alias"))
      client = Client.new("https://example.test", "synthetic")
      paths = [
        [ "../outside", "file" ], [ "a/../b", "file" ], [ "/absolute", "file" ],
        [ "images", "../file" ], [ "", "a\\file" ], [ "link/sub", "file" ],
        [ "", "alias" ], [ "images/birds", "file" ], [ "", "other" ]
      ]
      client.assets = paths.map { |path, filename| { "path" => path, "filename" => filename, "url" => "/asset" } }
      capture_io { client.download_all_assets("account", root) }
      assert_equal 2, client.requests
      assert_equal "picture", File.read(File.join(root, "images/birds/file"))
      assert_equal "picture", File.read(File.join(root, "other"))
      assert_equal [ "assets" ], Dir.children(dir)

      File.symlink(root, File.join(dir, "linked-root"))
      capture_io { client.download_all_assets("account", File.join(dir, "linked-root")) }
      assert_equal 0, client.requests
    end
  end
end
