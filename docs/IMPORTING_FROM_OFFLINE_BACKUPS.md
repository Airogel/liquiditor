# Importing a WordPress Site From an Offline Backup

`docs/CLONING_WEBSITES.md` documents the standard clone workflow, which
assumes the source site is **live** — reachable over HTTP, with a public
`/wp-json/wp/v2/*` REST API you can page through. This document covers the
variant workflow used when you only have an **offline backup** instead: a
`mysqldump` SQL file plus a `wp-content` files tarball, with no running
WordPress instance to query. This is common for client migrations where the
old host is being decommissioned, or the site was already taken down.

The overall shape of the job is the same (recon → extract & clean content →
resolve media → author `database.yml` → build templates → import → preview),
but several steps differ mechanically. Everything below is written up from a
real migration; adapt the specifics to whatever backup format you're handed.

---

## 0. Treat the backup as read-only, work in a scratch copy

If the backup lives in a shared/user-provided folder, don't extract,
decompress, or write into it. Copy whatever you need (the SQL dump, the
theme's PHP files, specific upload files) into a scratch directory (e.g. a
temp dir outside the repo) before touching it with any tool. This matters
because a backup folder is often the *only* copy of the source data — an
accidental overwrite while parsing it is unrecoverable.

## 1. Recon: get the dump into a real database instead of parsing SQL text

**Don't hand-roll a `mysqldump` parser.** A raw SQL dump uses
extended-insert syntax (`INSERT INTO x VALUES (...),(...),(...);`) with
backslash-escaped strings, embedded newlines, and multi-row statements that
span the entire table in one line for large tables. It's technically
parseable with a careful quote/escape-aware state machine, but every extra
hour spent hardening that parser is an hour not spent on the actual content
work, and it's easy to silently mis-parse a row (e.g. a product description
containing a comma inside a quoted string) without noticing.

Instead, stand up a disposable database and import the dump into it
properly:

```bash
# If you have Docker/Podman available (check `podman --version` /
# `docker --version` — don't assume; ask or check first):
podman machine start   # if using Podman on macOS and the machine isn't running
podman run -d --name site-import-mysql \
  -e MYSQL_ROOT_PASSWORD=rootpass \
  -e MYSQL_DATABASE=site_import \
  -p 3307:3306 \
  mysql:8.0 --default-authentication-plugin=mysql_native_password

# wait for it to accept connections, then import
podman exec -i site-import-mysql mysqladmin ping -uroot -prootpass --silent
podman exec -i site-import-mysql mysql -uroot -prootpass site_import < dump.sql
```

From there, use a real MySQL client to run targeted `SELECT`s (with
`JOIN`s across `wp_posts`/`wp_postmeta`/`wp_term_relationships`/etc.) instead
of regexing table dumps. This is dramatically more reliable for anything
relational — WooCommerce-style meta lookups (thumbnail IDs, gallery IDs,
price fields), menu item reconstruction (which needs 3-4 postmeta joins per
item), and taxonomy relationships all become simple SQL rather than manual
string-matching.

If neither Docker nor Podman is available, a plain-Ruby or Python MySQL
dump parser is a fallback (see the character-level tuple-splitting approach
in a state machine that tracks quote/escape state) — but reach for a real
database first if you can. It's faster to set up than it is to debug a
hand-rolled parser's edge cases.

**Practical tip:** if the host's shell doesn't have a MySQL client library
for your scripting language (`pymysql`, `mysql2`, etc.), a lightweight
virtualenv/local install of just that one dependency is usually enough —
don't skip straight to hand-parsing because the "proper" tool isn't
pre-installed.

## 2. Inventory via SQL, not REST pagination

Where the live-site workflow does:

```bash
curl -s "https://example.com/wp-json/wp/v2/pages?per_page=1" -D - -o /dev/null | grep -i x-wp-total
```

the offline equivalent is direct SQL:

```sql
SELECT post_type, post_status, COUNT(*) FROM wp_posts GROUP BY post_type, post_status;
```

This is actually a *strictly better* recon step than the REST API in one
respect: it surfaces post types and statuses the REST API won't expose by
default (custom post types like `product`, `shop_order_placehold`; draft/
auto-draft noise; revisions) in one query, rather than requiring you to
already know every post-type endpoint to check.

**Check `wp_options` for `active_plugins` early.** This tells you what was
actually running on the site, which can meaningfully disagree with what
tables/data exist (e.g. an e-commerce plugin's tables and product data can
still be present in the dump even if that plugin was deactivated before the
backup was taken — WordPress doesn't drop tables on deactivation). Don't
assume "the table has rows" means "the feature was live." Flag the
discrepancy to whoever requested the migration rather than guessing.

## 3. Content extraction: query + JSON dump, not per-page HTTP fetches

The live-site script (`scripts/clone_wordpress_site.rb`) fetches each page's
content with one HTTP request (or two, if working around the shortcode
trap — see below). Offline, there's no HTTP fetch at all: pull everything
you need in a handful of `SELECT`s and dump it to a local JSON file once,
then do all subsequent processing (HTML cleaning, image resolution, YAML
generation) against that JSON — it's faster to iterate on and easier to
inspect than re-querying the database every time you tweak the cleaning
logic.

```python
# one script, one JSON file, then iterate offline
cur.execute("SELECT ID, post_title, post_name, post_content FROM wp_posts WHERE post_type='page' AND post_status='publish'")
json.dump({"pages": cur.fetchall(), ...}, open("site_data.json", "w"))
```

### The shortcode trap still applies — check it the same way

`CLONING_WEBSITES.md` §3.1 describes checking whether `content.rendered`
from the REST API contains real HTML or literal, unrendered page-builder
shortcodes (`[et_pb_section ...]`). The equivalent check offline is to just
look at `post_content` directly from the SQL dump: if you see Gutenberg
block *comments* (`<!-- wp:paragraph -->`) wrapping ordinary HTML tags, the
content is directly usable (just strip the comments). If you see literal
bracketed shortcode text with no surrounding HTML, you have a page-builder
site where the shortcode never got rendered to storage, and there's no live
site to re-fetch rendered output from — you may need to render the
shortcodes yourself (a local WordPress + the same plugin, or in the worst
case, hand-authoring the content from a saved copy of the page's rendered
HTML/screenshots, if one exists in the backup).

### Image resolution: use the database, not `<img src>` scraping

For attachment/media resolution specifically, the offline path is more
precise than scraping rendered `<img>` tags: join `wp_posts`
(`post_type='attachment'`) to its `_wp_attached_file` postmeta to get the
exact relative upload path, and join product/gallery meta keys
(`_thumbnail_id`, `_product_image_gallery`, etc.) directly to attachment
IDs. This avoids the resize-suffix guessing (`-1024x576`) that's necessary
when scraping `<img src>` from rendered HTML, since you get the *original*
attached file path straight from the database. Still keep a basename-based
fallback search (with resize-suffix stripping) over the extracted
`wp-content/uploads` tree for any inline `<img src>` references inside page
body HTML that don't have a clean postmeta trail (e.g. images pasted
directly into a block by URL rather than picked from the media library).

### HTML cleaning logic is reusable as-is

The tag allowlist/unwrap/drop approach in `clone_wordpress_site.rb`'s
`clean_node`/`clean_html` (keep block/inline semantic tags, unwrap
`div`/`span`/wrapper soup, drop `script`/`style`/`form`/etc., strip
icon-font PUA glyphs, drop now-empty elements) applies unchanged to content
sourced from a database dump — only the *input* (a Ruby string already in
hand, vs. a Nokogiri-parsed live HTTP response) and the *image-resolution
callback* (local file lookup vs. HTTP download) need to change. Don't
rewrite the cleaning logic from scratch; port the function and swap its
inputs.

## 4. Publishing target: default to local-only, same as the live-site workflow

`CLONING_WEBSITES.md` §0 already recommends deciding "local preview only vs.
push live immediately" before starting. For an offline-backup migration this
decision usually resolves the same way it would for a live clone — build
`database.yml`, `rake import_yaml`, preview with `./bin/dev` — with one
difference: there is no live site to diff your local preview against for
visual QA (§7 in the live-site guide). Compensate with:

- Whatever CSS/branding assets shipped in the backup (the old theme's
  `style.css`, `theme.json`, header/footer template files if it's a custom
  theme) — read those directly for color palette, font choices, and
  layout structure instead of eyeballing screenshots of a running site.
- Scripted smoke tests instead of visual side-by-side comparison (next
  section).

## 5. Verification: scripted HTTP checks instead of visual side-by-side

Without a live original to compare against, verify the local Liquiditor
preview mechanically:

```bash
# every content path returns 200 with no Liquid errors
for p in about contact ...; do
  curl -s -o out.html -w "%{http_code}\n" "http://127.0.0.1:4567/$p"
  grep -i "liquid error\|undefined method\|NoMethodError" out.html
done

# every image referenced on every page actually resolves
grep -o 'src="/images/[^"]*"' out.html | sort -u | while read -r img; do
  curl -s -o /dev/null -w "%{http_code} $img\n" "http://127.0.0.1:4567$img"
done
```

Write this as a small shell script rather than inline one-liners — it's easy
to hit shell-quoting/loop-variable edge cases (especially with an empty
string as a loop item representing the homepage) that produce misleading
"command not found" noise unrelated to the actual check. A `.sh` file with
`set -e` and a proper `for p in (...)` array is more reliable than
constructing the same loop ad hoc in every command.

## 6. Two Liquiditor-specific gotchas discovered along the way

Not specific to offline-backup imports, but worth knowing before you spend
time debugging them mid-migration:

- **`{% query collection: "X" %}` fails silently (returns zero results) if
  used on collection `X`'s own index page.** The tag's variable-resolution
  fallback treats the literal collection-handle string as a possible Liquid
  variable reference *first* — and on that exact page, a variable with that
  same name is already in context (the page's own built-in entries data),
  so the literal string never gets used as intended. Use the built-in
  `{{ X.entries }}` + `{{ pagination }}` on a collection's own index
  template; reserve `{% query %}` for pulling in a *different* collection's
  entries.
- **Local index-page pagination is hardcoded to 10 entries per page**
  (`Database.build_assigns_for_index` in `lib/database.rb`), regardless of
  any `per_page` you configure once live. If a collection has more than 10
  entries, local preview will only show the first 10 and generate a "next
  page" link to a `/collection/page/2`-style URL that the local dev router
  doesn't handle (404s locally only). This is a preview-only limitation —
  set the real collection's `index_per_page` appropriately when you
  actually create it on the CMS.

---

## Summary: what actually changes vs. the live-site guide

| Step | Live site (`CLONING_WEBSITES.md`) | Offline backup |
|------|-----------------------------------|----------------|
| Recon | `curl` the REST API | Import dump into a real DB (Podman/Docker), query with SQL |
| Content fetch | One (or two) HTTP requests per entry | One batch SQL export to JSON, then process offline |
| Shortcode-trap check | Compare `content.rendered` vs. live page HTML | Inspect `post_content` directly for block comments vs. raw shortcodes |
| Image resolution | Scrape `<img src>`/`data-lazy-src`, download over HTTP | Join attachment postmeta for exact original paths, copy from extracted `wp-content/uploads` |
| HTML cleaning | Same `clean_html`/`clean_node` logic | Same logic, different input/image-resolution callback |
| Nav reconstruction | Read `<nav>` out of rendered homepage HTML | Query `wp_posts`/`wp_postmeta` for `nav_menu_item` + `_menu_item_*` meta directly (more reliable — gets exact target IDs/types, not just link text/hrefs) |
| Visual QA | Side-by-side against the live site | Scripted HTTP/image-existence checks (no live original to compare) |
