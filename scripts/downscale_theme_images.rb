#!/usr/bin/env ruby
# frozen_string_literal: true

#
# Resizes/recompresses everything in themes/{THEME}/assets/images so a
# cloned site doesn't drag tens or hundreds of MB of full-resolution stock
# photography and MLS-style real-estate galleries into the repo:
#
#   - Anything wider than MAX_WIDTH is downsized (aspect preserved).
#   - JPEGs are recompressed at quality 82.
#   - Large PNGs (> PNG_TO_JPG_THRESHOLD) are almost always photos saved
#     in the wrong format by the source site (WordPress media libraries do
#     this constantly) — these are flattened and converted to JPEG, which
#     is dramatically smaller for photographic content. Small PNGs (icons,
#     logos, badges — usually need transparency) are left as PNG.
#
# Requires ImageMagick (`brew install imagemagick`).
#
# Run dedupe_theme_images.rb FIRST — no point resizing images you're about
# to delete as duplicates.
#
# Usage:
#   ruby scripts/downscale_theme_images.rb themes/my_theme

require "fileutils"
require "shellwords"

MAX_WIDTH = 1600
PNG_TO_JPG_THRESHOLD = 200 * 1024

theme = ARGV[0] || raise("usage: downscale_theme_images.rb <theme_dir>")
images_dir = File.join(theme, "assets", "images")
db_yml = File.join(theme, "database.yml")

def identify_width(path)
  `magick identify -format "%w" #{Shellwords.escape(path)}`.to_i
rescue
  0
end

renames = {}
before_total = 0
after_total = 0

Dir.glob(File.join(images_dir, "*")).sort.each do |path|
  next unless File.file?(path)
  ext = File.extname(path).downcase
  next unless %w[.jpg .jpeg .png .webp].include?(ext)

  before_total += File.size(path)
  width = identify_width(path)
  resize_arg = width > MAX_WIDTH ? "-resize #{MAX_WIDTH}x#{MAX_WIDTH}\\>" : ""

  if ext == ".png" && File.size(path) > PNG_TO_JPG_THRESHOLD
    jpg_path = path.sub(/\.png\z/i, ".jpg")
    system("magick #{Shellwords.escape(path)} #{resize_arg} -background white -flatten -quality 82 -strip #{Shellwords.escape(jpg_path)}")
    if File.exist?(jpg_path)
      File.delete(path)
      renames[File.basename(path)] = File.basename(jpg_path)
      after_total += File.size(jpg_path)
    else
      after_total += File.size(path)
    end
  elsif ext == ".png"
    system("magick #{Shellwords.escape(path)} #{resize_arg} -strip -define png:compression-level=9 #{Shellwords.escape(path)}")
    after_total += File.size(path)
  else
    system("magick #{Shellwords.escape(path)} #{resize_arg} -quality 82 -strip #{Shellwords.escape(path)}")
    after_total += File.size(path)
  end
end

if File.exist?(db_yml) && renames.any?
  content = File.read(db_yml)
  renames.each { |old_name, new_name| content = content.gsub("/images/#{old_name}", "/images/#{new_name}") }
  File.write(db_yml, content)
end

puts "#{theme}: #{(before_total / 1024.0 / 1024.0).round(1)}MB -> #{(after_total / 1024.0 / 1024.0).round(1)}MB, converted #{renames.size} large PNGs to JPEG"
puts "Next: bundle exec rake \"import_yaml[#{File.basename(theme)}]\"" if renames.any?
