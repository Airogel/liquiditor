# Rebuild a public website in Liquiditor

The [WordPress clone script](../scripts/clone_wordpress_site.rb) is a reference implementation for importing a public site's content and media into a local theme. It ships with an example configuration. An offline database and media archive need a different extraction step. [Offline backups](IMPORTING_FROM_OFFLINE_BACKUPS.md)

## 1. Inventory the site

Record the source URL, title, destination collection, and template for each page to migrate. Use the actual permalink and menu hierarchy. Check the homepage and footer for contact details and links that may be absent from the content API. Identify behavior that needs separate work, such as checkout, authenticated pages, or form delivery.

On a WordPress site, compare a representative REST entry with its published page before importing a whole collection. Some builders leave shortcodes in `content.rendered`. In that case, extract the article from the public page. Keep headers, related-post cards, and footers out of the body.

## 2. Build the import

1. Scaffold a theme, then add a site-specific configuration to a working copy of the clone script. Its `CONFIGS` entries map source page slugs, extra collections, menus, site details, and forms. [Theme creation](CREATING_THEMES.md)
2. Parse HTML to retain meaningful headings, paragraphs, lists, tables, links, and images. Remove builder wrappers, scripts, and empty elements. Check excerpts for leftover shortcodes.
3. Resolve image URLs against the source page. Check lazy-loading attributes when `src` is a placeholder. Preserve alt text, natural dimensions, and captions. Deduplicate repeated assets. The [deduplication](../scripts/dedupe_theme_images.rb) and [downscaling](../scripts/downscale_theme_images.rb) scripts contain their usage instructions.
4. Generate `themes/my_theme/database.yml`. Include content paths, entries, navigation, globals, and form definitions as applicable. Preserve original paths or record a redirect mapping. Compare distinct destination paths with the source inventory to catch collisions.
5. Run the importer. This replaces the local theme cache.

```sh
bundle exec ruby scripts/clone_wordpress_site.rb YOUR_CONFIG_KEY
bundle exec rake 'import_yaml[my_theme]'
```

## 3. Preview and verify

Rebuild the header and footer as layout partials and load navigation from the theme's data. Use collection-specific entry templates for repeated page types. Check the homepage, an index, a nested entry, an image-heavy page, and a form in the preview. Compare desktop and narrow viewports against the source. Follow internal links and check that images resolve without the source site.

## 4. Publish when requested

The YAML import and asset build are local. For a CMS migration, provision the destination schema and content with the [CMS import workflow](AIROGEL_CMS_IMPORT_GUIDE.md). Upload the prepared templates and assets, assign them to collections, and verify the destination site's rendered paths before changing domains.
