# Import a WordPress backup into Liquiditor

Start with a copy of the SQL dump and `wp-content` archive. Keep the originals intact. Restore the dump into a disposable local MySQL or MariaDB database compatible with the backup. The SQL below is for the **source WordPress database**. Liquiditor content goes through its YAML importer and CLI.

## Inventory the source

Replace `wp_` with the dump's actual table prefix.

```sql
SELECT post_type, post_status, COUNT(*)
FROM wp_posts
GROUP BY post_type, post_status
ORDER BY post_type, post_status;
```

- Export IDs, parents, slugs, titles, dates, and body HTML for the post types in scope. Count drafts separately. Keep a source-ID-to-destination-handle map for internal links and relationships.
- For media, join attachment IDs to the `_wp_attached_file` post metadata and locate the originals under `wp-content/uploads`. Resolve featured images through `_thumbnail_id`. Also check inline image URLs and resized filenames.
- For menus, read `nav_menu_item` posts, the `nav_menu` taxonomy relationships, and the `_menu_item_*` metadata. Preserve item targets, ordering, and parent IDs.
- Inspect `post_content` before importing. Ordinary HTML can be cleaned directly. Page-builder shortcodes can require a local copy of WordPress with the original plugin to recover their rendered content.

## Build and verify the local preview

Map content into the theme's `database.yml`, copy approved media into `assets/`, and build the entry and listing templates. The local importer reads entry arrays keyed by collection handle and a `content_paths` map keyed by route. For example, this excerpt connects a page to its templates.

```yaml
content_paths:
  about:
    content_key: page
    content: about
    template: page
    layout: theme
page:
  - handle: about
    title: About us
    body: '<p>Meet the team.</p>'
```

Run `bundle exec rake 'import_yaml[my_theme]'` from Liquiditor with a trusted export. It replaces the theme's cached content. Compare counts by collection with the source inventory. [Importer](../Rakefile)

Run `bin/dev` with the theme selected. Check the homepage, representative entries and listings, nested navigation, and media links. For an index with multiple pages, use a `paginate` block over the collection's entries and iterate `paginate.items`. In the local preview, request page two with `?page=2`. Production listing paths use `/page/2`. [Rendering differences](../../docs/liquiditor-rendering-parity.md)

Compare the preview with any screenshots, stylesheets, or templates provided in the backup. Record unresolved links, missing media, and features that depended on WordPress plugins before publishing. [Theme publishing workflow](CREATING_THEMES.md#build-for-publication)
