# Import content into a CMS account

Use this workflow when the destination is a live CMS account. For a local-only reconstruction, see [Cloning a website](CLONING_WEBSITES.md) or [Importing an offline backup](IMPORTING_FROM_OFFLINE_BACKUPS.md).

## Import order

1. Select the account and API host in the theme's `.env`. Inspect existing collections, blueprints, globals, and navigation before creating anything.
2. Map source types to collection and blueprint handles. Create the blueprints, then the collections that use them. Keep the source URL structure in the routing pattern.
3. Upload media and templates before assigning their IDs or handles. Read back the uploaded assets. For unreachable source images, retain the original URL in your import notes and resolve it before using it in a published template.
4. Create entries using the field handles on each blueprint. Set publication state explicitly. Supply `published_at` for collections with date-based routing. Create referenced entries before setting entity fields on their dependents.
5. Create menus and link items to the imported entries. Set globals and assign layouts and templates. Check the homepage, an index, an individual entry, and a linked asset.
6. Run `download_database` to refresh the local preview from the CMS. Use `get_entry` when checking exactly what the server persisted.

## CLI example

Run these commands from Liquiditor. Here `posts` already has a blueprint containing `body`.

```sh
bin/airogelcms my_theme get_collection --id=posts
bin/airogelcms my_theme create_entry --collection=posts --handle=spring-update \
  --title="Spring update" --published=false --body="<p>New hours start in April.</p>"
bin/airogelcms my_theme get_entry --collection=posts --id=spring-update
bin/airogelcms my_theme download_database --include-unpublished
```

On REST-backed CLI entry writes, pass each field as its own option. `upload_theme` uploads templates and assets. It cannot publish source content from `database.yml` or the SQLite cache.

## WordPress sources

The [WordPress clone script](../scripts/clone_wordpress_site.rb) imports from a site's REST responses using a site-specific configuration. The CLI's `parse_wordpress` action references a WXR parser that is absent from this repository. For a database backup and media archive, follow the [offline workflow](IMPORTING_FROM_OFFLINE_BACKUPS.md).

## MCP imports

With an authenticated content MCP client, use `accounts_list` to choose the destination. The same dependency order applies. `entries_save` takes the custom values inside `fields`. `assets_upload_from_url` downloads in the background, so verify completion before assigning the image. Fetch the existing schema before using `blueprints_save` or `globals_save` with a replacement `fields` list.
