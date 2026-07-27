#!/usr/bin/env ruby
# frozen_string_literal: true

#
# Removes byte-identical duplicate files from themes/{THEME}/assets/images
# and rewrites the surviving filename into themes/{THEME}/database.yml.
#
# Why duplicates happen: the clone script (clone_wordpress_site.rb) can
# legitimately download the same physical image twice under different
# names if the source site references it via more than one URL variant
# (e.g. a WordPress responsive `-400x250` size AND the full-size original,
# or the same upload linked from two different pages during separate
# script runs). This is a cheap, safe cleanup pass — always run it before
# downscale_theme_images.rb so you're not resizing images you're about to
# delete anyway.
#
# Usage:
#   ruby scripts/dedupe_theme_images.rb themes/my_theme

require "digest"
require "fileutils"

theme = ARGV[0] || raise("usage: dedupe_theme_images.rb <theme_dir>")
images_dir = File.join(theme, "assets", "images")
db_yml = File.join(theme, "database.yml")

by_hash = Hash.new { |h, k| h[k] = [] }
Dir.glob(File.join(images_dir, "*")).each do |path|
  next unless File.file?(path)
  by_hash[Digest::MD5.file(path).hexdigest] << path
end

renames = {}
removed = 0
saved_bytes = 0

by_hash.each_value do |paths|
  next if paths.size < 2
  # Keep the shortest filename (the one WITHOUT a disambiguation hash
  # suffix, if any — see download_image in clone_wordpress_site.rb).
  canonical = paths.min_by { |p| File.basename(p).length }
  (paths - [ canonical ]).each do |dup|
    saved_bytes += File.size(dup)
    renames[File.basename(dup)] = File.basename(canonical)
    File.delete(dup)
    removed += 1
  end
end

if File.exist?(db_yml) && renames.any?
  content = File.read(db_yml)
  renames.each { |dup_name, canonical_name| content = content.gsub("/images/#{dup_name}", "/images/#{canonical_name}") }
  File.write(db_yml, content)
end

puts "#{theme}: removed #{removed} duplicate files, saved #{(saved_bytes / 1024.0 / 1024.0).round(1)}MB, rewrote #{renames.size} refs in database.yml"
puts "Next: bundle exec rake \"import_yaml[#{File.basename(theme)}]\"" if renames.any?
