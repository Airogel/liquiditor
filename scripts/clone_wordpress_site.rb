#!/usr/bin/env ruby
# frozen_string_literal: true
#
# Reference implementation for cloning a public WordPress site's content into
# a Liquiditor theme's themes/{THEME}/database.yml (consumed by
# `rake import_yaml[THEME]`). See ../docs/CLONING_WEBSITES.md for the full
# process this script is one step of.
#
# This file ships with one illustrative example config (see CONFIGS below).
# To clone a real site: add a new CONFIGS entry, point `base` at that site,
# and rebuild `page_slugs` / `extra_collections` / `navigation` / `site` /
# `forms` from that site's own page list and nav (see
# docs/CLONING_WEBSITES.md Step 1 for how to inventory those). The
# scraping/cleaning logic itself (fetch_all, clean_html, download_image,
# ...) is site-agnostic and normally does not need to change.
#
# Usage:
#   bundle exec ruby scripts/clone_wordpress_site.rb <config_key>

require "net/http"
require "uri"
require "json"
require "yaml"
require "fileutils"
require "nokogiri"
require "cgi"
require "digest"

REPO_ROOT = File.expand_path("..", __dir__)

UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) Liquiditor-Clone-Tool/1.0"

def http_get(url)
  uri = URI(url)
  res = Net::HTTP.start(uri.host, uri.port, use_ssl: true, read_timeout: 30) do |http|
    http.get(uri.request_uri, { "User-Agent" => UA })
  end
  raise "GET #{url} => #{res.code}" unless res.code.to_i == 200
  res.body
end

def http_get_json(url)
  JSON.parse(http_get(url))
end

# WordPress REST API's content.rendered often contains raw, un-expanded
# page-builder shortcodes (Divi, and some Elementor setups, hook their
# shortcode/widget renderer outside the plain `the_content` filter chain
# used by the REST controller — so you get literal `[et_pb_section ...]`
# text back instead of HTML). To get real rendered HTML we fetch the live
# page and pull out the WordPress core `<article id="post-{id}">` node,
# which uniquely identifies this entry's content root regardless of how
# many nested `<article>` cards (blog feeds, related posts) appear
# elsewhere on the same page.
#
# Always spot-check one page's wp-json content.rendered before trusting it —
# if it contains bracketed shortcode text instead of HTML, you need this
# live-fetch path. If it's already clean HTML, you can skip this and use
# content.rendered directly (faster, one request per entry instead of two).
def fetch_live_content(link, id)
  html = http_get(link)
  doc = Nokogiri::HTML(html)
  node = doc.at_css("article#post-#{id}")
  node ? node.inner_html : ""
rescue => e
  warn "  ! live fetch failed for #{link}: #{e.message}"
  ""
end

def fetch_all(base, endpoint, per_page: 100)
  page = 1
  out = []
  loop do
    url = "#{base}/wp-json/wp/v2/#{endpoint}?per_page=#{per_page}&page=#{page}"
    uri = URI(url)
    res = Net::HTTP.start(uri.host, uri.port, use_ssl: true) do |http|
      http.get(uri.request_uri, { "User-Agent" => UA })
    end
    break if res.code.to_i == 400 # past last page
    raise "GET #{url} => #{res.code}" unless res.code.to_i == 200
    batch = JSON.parse(res.body)
    break if batch.empty?
    out.concat(batch)
    total_pages = (res["x-wp-totalpages"] || "1").to_i
    break if page >= total_pages
    page += 1
  end
  out
end

$image_cache = {} # url -> local relative path (e.g. "images/foo.jpg")

def download_image(url, assets_dir)
  return nil if url.nil? || url.empty? || url.start_with?("data:")
  return $image_cache[url] if $image_cache.key?(url)

  begin
    uri = URI(url)
    basename = File.basename(uri.path)
    basename = "img_#{Digest::MD5.hexdigest(url)[0, 8]}" if basename.nil? || basename.empty?
    basename = CGI.unescape(basename)
    ext = File.extname(basename)
    stem = File.basename(basename, ext)
    stem = stem.gsub(/[^a-zA-Z0-9_\-\.]/, "-")
    local_name = "#{stem}#{ext}"

    dest_dir = File.join(assets_dir, "images")
    FileUtils.mkdir_p(dest_dir)
    dest_path = File.join(dest_dir, local_name)

    # Dedup on disk: if a different URL maps to the same filename, disambiguate.
    if File.exist?(dest_path) && !$image_cache.value?("images/#{local_name}")
      local_name = "#{stem}-#{Digest::MD5.hexdigest(url)[0, 6]}#{ext}"
      dest_path = File.join(dest_dir, local_name)
    end

    unless File.exist?(dest_path)
      res = Net::HTTP.start(uri.host, uri.port, use_ssl: true, read_timeout: 30) do |http|
        http.get(uri.request_uri, { "User-Agent" => UA })
      end
      unless res.code.to_i == 200
        warn "  ! image #{url} => #{res.code}"
        return nil
      end
      File.binwrite(dest_path, res.body)
    end

    rel = "images/#{local_name}"
    $image_cache[url] = rel
    rel
  rescue => e
    warn "  ! image #{url} failed: #{e.message}"
    nil
  end
end

# Pick the best real src out of lazy-load markup (WP Rocket, a11y/perf
# plugins, and some themes rewrite src to a blank placeholder and stash the
# real URL in data-lazy-src / data-lazy-srcset or data-src / data-srcset).
def real_img_src(node)
  src = node["data-lazy-src"] || node["data-src"] || node["src"]
  if src.nil? || src.start_with?("data:")
    srcset = node["data-lazy-srcset"] || node["data-srcset"] || node["srcset"]
    if srcset
      candidates = srcset.split(",").map(&:strip).map do |c|
        parts = c.split(/\s+/)
        [parts[0], parts[1].to_i]
      end
      best = candidates.max_by { |_, w| w }
      src = best && best[0]
    end
  end
  src
end

BLOCK_TAGS = %w[h1 h2 h3 h4 h5 h6 p ul ol li blockquote table thead tbody tr td th].freeze
INLINE_TAGS = %w[strong b em i a img br hr].freeze
UNWRAP_TAGS = %w[div span section article figure figcaption font].freeze
DROP_TAGS = %w[script style noscript iframe svg form button input select textarea nav header footer path defs].freeze

# Recursively rebuilds a node tree keeping only a safe, semantic subset of
# tags. Page-builder wrapper divs (Divi's et_pb_section/et_pb_row/et_pb_column,
# Elementor's elementor-* divs, etc.) are "unwrapped": the div itself is
# discarded but its children are kept and re-parented up a level. Repeat
# enough times and the wrapper soup collapses down to plain headings,
# paragraphs, lists, links and images — which is exactly what renders well
# inside a Tailwind Typography `prose` container.
def clean_node(node, out_doc, site_base, assets_dir)
  results = []
  node.children.each do |child|
    if child.text?
      txt = child.text
      next if txt.strip.empty?
      # Icon-font glyphs (Divi's ETmodules, Font Awesome via <i> ligatures,
      # etc.) land in the Unicode Private Use Area (U+E000-U+F8FF) and
      # render as tofu boxes once the icon font isn't loaded. Drop them.
      next if txt.strip.chars.all? { |c| c.ord.between?(0xE000, 0xF8FF) }
      results << Nokogiri::XML::Text.new(txt, out_doc)
    elsif child.comment?
      next
    elsif child.element?
      name = child.name.downcase
      next if DROP_TAGS.include?(name)
      classes = (child["class"] || "").to_s
      # Known icon-font / chrome wrapper classes worth naming explicitly;
      # extend this list per-site as you spot more during QA.
      next if classes.include?("et-pb-icon") || classes.include?("et_pb_font_icon") || classes.include?("et_pb_social_media_follow") || classes.include?("a11y-toolbar")

      if name == "img"
        src = real_img_src(child)
        next unless src
        src = URI.join(site_base + "/", src).to_s rescue src
        local = download_image(src, assets_dir)
        next unless local
        img = Nokogiri::XML::Node.new("img", out_doc)
        img["src"] = "/#{local}"
        img["alt"] = (child["alt"] || "").to_s
        img["loading"] = "lazy"
        # Most builders keep the original width/height attrs even through
        # lazy-load rewriting; use them to tell small decorative icons
        # (which must NOT be stretched to full column width) from real
        # content photos.
        width = child["width"].to_i
        img["class"] = if width.positive? && width <= 160
          "mx-auto block h-16 w-16 object-contain my-2"
        else
          "rounded-xl max-w-full h-auto my-4 mx-auto"
        end
        results << img
        next
      end

      if BLOCK_TAGS.include?(name) || INLINE_TAGS.include?(name)
        el = Nokogiri::XML::Node.new(name, out_doc)
        if name == "a"
          href = child["href"].to_s
          if href.start_with?(site_base)
            href = href.sub(site_base, "")
            href = "/" if href.empty?
            href = href.chomp("/")
            href = "/" if href.empty?
          end
          el["href"] = href
          el["target"] = child["target"] if child["target"] == "_blank"
        end
        inner = clean_node(child, out_doc, site_base, assets_dir)
        inner.each { |n| el.add_child(n) }
        # Drop empty elements with no text and no images (stray icon-only
        # wrappers, empty formatting tags left after icon-glyph stripping).
        if (BLOCK_TAGS + %w[a strong b em i]).include?(name) && el.content.strip.empty? && el.css("img").empty?
          next
        end
        results << el
        next
      end

      # Anything else (div, span, section, article, figure...) is unwrapped:
      # discard the tag, keep its cleaned children.
      results.concat(clean_node(child, out_doc, site_base, assets_dir))
    end
  end
  results
end

def clean_html(html, site_base, assets_dir)
  return "" if html.nil? || html.strip.empty?
  frag = Nokogiri::HTML::DocumentFragment.parse(html)
  out_doc = Nokogiri::HTML::Document.new
  nodes = clean_node(frag, out_doc, site_base, assets_dir)
  wrapper = Nokogiri::XML::Node.new("div", out_doc)
  nodes.each { |n| wrapper.add_child(n) }
  html_out = wrapper.children.map(&:to_html).join("\n")
  html_out.gsub(/\n{3,}/, "\n\n").strip
end

def plain_text(html)
  Nokogiri::HTML::DocumentFragment.parse(html.to_s).text.gsub(/\s+/, " ").strip
end

def handle_from_slug(slug)
  slug.to_s
end

def process_site(cfg)
  base = cfg[:base]
  theme = cfg[:theme]
  theme_dir = File.join(REPO_ROOT, "themes", theme)
  assets_dir = File.join(theme_dir, "assets")
  FileUtils.mkdir_p(assets_dir)

  puts "== #{theme} : fetching pages =="
  pages = fetch_all(base, "pages?_fields=id,slug,title,link,menu_order")
  puts "  #{pages.size} pages"

  puts "== #{theme} : fetching posts =="
  posts = fetch_all(base, "posts?_fields=id,slug,title,link,date,featured_media,categories")
  puts "  #{posts.size} posts"

  media_cache = {}
  fetch_media = lambda do |id|
    return nil if id.nil? || id == 0
    return media_cache[id] if media_cache.key?(id)
    begin
      m = http_get_json("#{base}/wp-json/wp/v2/media/#{id}")
      media_cache[id] = m["source_url"]
    rescue => e
      warn "  ! media #{id} failed: #{e.message}"
      media_cache[id] = nil
    end
  end

  cats_cache = http_get_json("#{base}/wp-json/wp/v2/categories?per_page=100") rescue []
  cat_name = ->(id) { (cats_cache.find { |c| c["id"] == id } || {})["name"] }

  by_slug = {}
  pages.each { |p| by_slug[p["slug"]] = p }

  data = { "content_paths" => {} }

  # ---- page collection ----
  page_entries = []
  cfg[:page_slugs].each do |slug, opts|
    p = by_slug[slug]
    unless p
      warn "  ! missing page slug #{slug}"
      next
    end
    raw_html = fetch_live_content(p["link"], p["id"])
    body_html = clean_html(raw_html, base, assets_dir)
    handle = opts[:handle] || handle_from_slug(slug)
    page_entries << {
      "handle" => handle,
      "title" => CGI.unescape_html(p["title"]["rendered"]),
      "body" => body_html,
    }
    path = opts[:path] || handle
    data["content_paths"][path] = {
      "content_key" => "page",
      "content" => handle,
      "template" => opts[:template] || "page",
      "layout" => "theme",
    }
    puts "  page: #{slug} -> /#{path} (#{body_html.bytesize}b, #{body_html.scan("<img").size} imgs)"
  end
  data["page"] = page_entries

  # ---- extra collections (location / community / whatever repeating
  # content type this site has) ----
  (cfg[:extra_collections] || {}).each do |coll_handle, coll_cfg|
    entries = []
    coll_cfg[:slugs].each do |slug|
      p = by_slug[slug]
      unless p
        warn "  ! missing #{coll_handle} slug #{slug}"
        next
      end
      raw_html = fetch_live_content(p["link"], p["id"])
      body_html = clean_html(raw_html, base, assets_dir)
      handle = handle_from_slug(slug)
      entries << {
        "handle" => handle,
        "title" => CGI.unescape_html(p["title"]["rendered"]),
        "body" => body_html,
      }
      # IMPORTANT: WordPress serves every page at a flat root-level
      # permalink (example.com/downtown/, not /locations/downtown/), and
      # the internal-link rewriter above already points body content at
      # those bare root paths — so entry routes must be root-level too, or
      # every in-content link breaks. Don't nest under a prefix here.
      path = handle
      data["content_paths"][path] = {
        "content_key" => coll_handle,
        "content" => handle,
        "template" => coll_cfg[:template],
        "layout" => "theme",
      }
    end
    data[coll_handle] = entries
    if coll_cfg[:index_path]
      data["content_paths"][coll_cfg[:index_path]] = {
        "content_key" => coll_handle,
        "content" => "_index",
        "template" => coll_cfg[:index_template],
        "layout" => "theme",
      }
    end
    puts "  #{coll_handle}: #{entries.size} entries"
  end

  # ---- post collection (blog) ----
  post_entries = []
  posts.each do |post|
    raw_html = fetch_live_content(post["link"], post["id"])
    body_html = clean_html(raw_html, base, assets_dir)
    excerpt_text = plain_text(body_html)
    featured_url = fetch_media.call(post["featured_media"])
    featured_local = featured_url ? download_image(featured_url, assets_dir) : nil
    cat_names = (post["categories"] || []).map { |id| cat_name.call(id) }.compact
    handle = handle_from_slug(post["slug"])
    post_entries << {
      "handle" => handle,
      "title" => CGI.unescape_html(post["title"]["rendered"]),
      "body" => body_html,
      "excerpt" => excerpt_text[0, 300],
      "published_at" => post["date"],
      "featured_image" => featured_local ? "/#{featured_local}" : nil,
      "categories" => cat_names,
    }
    data["content_paths"][handle] = {
      "content_key" => "post",
      "content" => handle,
      "template" => "post",
      "layout" => "theme",
    }
  end
  data["post"] = post_entries
  data["content_paths"][cfg[:blog_prefix]] = {
    "content_key" => "post",
    "content" => "_index",
    "template" => "post-index",
    "layout" => "theme",
  }
  puts "  post: #{post_entries.size} entries"

  # ---- site global, navigation, forms: hand-authored, not scraped ----
  data["site"] = cfg[:site]
  data["navigation"] = cfg[:navigation]
  data["forms"] = cfg[:forms] if cfg[:forms]

  expected_paths = page_entries.size + post_entries.size +
    (cfg[:extra_collections] || {}).sum { |_, c| c[:slugs].size + (c[:index_path] ? 1 : 0) } + 1
  if data["content_paths"].size != expected_paths
    warn "  !! content_paths collision: expected #{expected_paths} routes, got #{data["content_paths"].size} (some entries share a slug — check for duplicate handles across collections)"
  end

  out_path = File.join(theme_dir, "database.yml")
  File.write(out_path, data.to_yaml)
  puts "== wrote #{out_path} =="
end

# ---------------------------------------------------------------------------
# Example config — fill in a real site's own inventory here (see
# docs/CLONING_WEBSITES.md Step 1 for how to gather it: page list, nav,
# brand tokens, contact info). `page_slugs` keys are the source site's real
# WordPress slugs; `extra_collections` is for whatever repeating content
# type the site has (locations, team members, case studies, ...) — omit it
# entirely if the site doesn't have one. Add one entry per site under
# CONFIGS and run with that key.
# ---------------------------------------------------------------------------

CONFIGS = {
  "example" => {
    base: "https://example.com",
    theme: "example_theme",
    blog_prefix: "blog",
    page_slugs: {
      "home-page" => { handle: "index", path: "index", template: "index" },
      "about" => {},
      "services" => {},
      "contact" => { template: "contact" },
      "privacy-policy" => {},
    },
    extra_collections: {
      "location" => {
        template: "location",
        index_path: "locations",
        index_template: "location-index",
        slugs: %w[downtown eastside westside],
      },
    },
    site: {
      "title" => "Example Co",
      "description" => "One-line site description, used as the default meta description.",
      "phone" => "555-555-0100",
      "email" => "hello@example.com",
      "address" => "123 Main St, Anytown, ST 00000",
      "facebook_url" => "https://www.facebook.com/example",
      "instagram_url" => "https://www.instagram.com/example",
    },
    navigation: {
      "menu" => [
        { "title" => "About", "url" => "/about" },
        { "title" => "Services", "url" => "/services" },
        { "title" => "Blog", "url" => "/blog" },
        { "title" => "Contact", "url" => "/contact" },
      ],
    },
    forms: {
      "contact" => {
        "title" => "Contact Form",
        "collection" => "contact_submissions",
        "success_message" => "Thanks for reaching out! We'll be in touch shortly.",
        "fields" => [
          { "handle" => "name", "type" => "text", "label" => "Name" },
          { "handle" => "email", "type" => "text", "label" => "Email" },
          { "handle" => "phone", "type" => "text", "label" => "Phone" },
          { "handle" => "message", "type" => "text", "label" => "Message" },
        ],
      },
    },
  },
}.freeze

config_key = ARGV[0]
config = CONFIGS[config_key]
unless config
  warn "Usage: bundle exec ruby scripts/clone_wordpress_site.rb <#{CONFIGS.keys.join('|')}>"
  warn "(edit the CONFIGS hash in this file to add a new site)"
  exit 1
end
process_site(config)
