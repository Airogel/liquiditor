# Cloning a Public Website into a Liquiditor Theme

This documents the end-to-end process for turning an existing public website
(a competitor's site, a client's current WordPress site you're migrating,
etc.) into a Liquiditor theme: a clean Tailwind/Liquid rebuild with the
site's real copy, real images, and real navigation — not a placeholder demo.

It was written up from a real WordPress/Divi site clone, and
`scripts/clone_wordpress_site.rb` ships with a worked example config you can
copy and adapt for a new site.

**Scope note:** this process only ever touches a site's *public* pages via
its normal public URLs and (if available) its public REST API. It does not
require or use admin credentials, and it doesn't copy any private/gated
content. It's meant for legitimate use cases — building a redesign demo,
migrating a client's own site, competitive/pitch mockups — not for scraping
someone else's site to republish as your own.

---

## 0. Decide scope and fidelity before writing any code

A "clone" can mean wildly different amounts of work. Before starting,
nail down three things (ask the user if they haven't said):

1. **Coverage** — every page and every blog post, or just the core
   marketing pages plus one working example of each repeating pattern
   (one location page, one blog post)? Real sites frequently have 10-40x
   more long-tail pages (city/SEO landing pages, blog archives) than
   "real" pages. Check this early ([Step 1](#1-recon-inventory-the-site)) —
   it changes the estimate a lot.
2. **Fidelity** — a clean rebuild using the target theme's normal
   Tailwind/Liquid conventions (recommended — matches how Liquiditor
   themes are meant to be built, stays maintainable), vs. a pixel-faithful
   raw-HTML clone (faster to eyeball as "identical," but produces markup
   that fights the Tailwind/Liquid system and is hard to maintain).
3. **Publish target** — local preview only for now (`database.yml` +
   `rake import_yaml`, no Airogel account needed), or also registering an
   account and pushing live via `bin/airogelcms` right away.

Everything below assumes: full coverage, clean Tailwind rebuild, local
preview only — adjust as needed.

---

## 1. Recon: inventory the site

Before scaffolding anything, spend 15-20 minutes understanding what you're
actually cloning.

### Is it WordPress, and is the REST API public?

```bash
curl -s "https://example.com/wp-json/" | python3 -m json.tool | head -20
```

A 200 response with a `routes` object means the site exposes its public
content via `/wp-json/wp/v2/*` with **no authentication required** —
`pages`, `posts`, `media`, `categories`, etc. This is enormously better
than scraping rendered HTML for text/data (titles, dates, categories, media
URLs) even though, as covered in Step 4, you often still need the rendered
HTML for the actual page *body*.

```bash
curl -s "https://example.com/wp-json/wp/v2/pages?per_page=1" -D - -o /dev/null | grep -i x-wp-total
curl -s "https://example.com/wp-json/wp/v2/posts?per_page=1" -D - -o /dev/null | grep -i x-wp-total
```

gives you total page/post counts immediately — this is where you discover
"12 real pages" vs. "39 pages, 24 of which are near-identical city landing
pages."

### Get the real page list and classify it

```bash
curl -s "https://example.com/wp-json/wp/v2/pages?per_page=100&_fields=id,slug,title,link" \
  | python3 -c "import json,sys; [print(p['id'], p['slug'], '|', p['title']['rendered']) for p in json.load(sys.stdin)]"
```

Sort these into: core marketing pages, one or more "repeating pattern"
collections (locations, communities, team members, case studies...), and
low-value boilerplate (thank-you, privacy-policy) you'll still clone
because it's cheap, but won't design specially.

### Get the real navigation

The public API's `/wp/v2/menu-locations` endpoint is usually
**unauthenticated-403** even when everything else is public. Don't fight
it — just read the nav straight out of the rendered homepage HTML:

```bash
curl -s -A "Mozilla/5.0" "https://example.com/" -o /tmp/home.html
python3 -c "
import re
html = open('/tmp/home.html').read()
m = re.search(r'<nav.*?</nav>', html, re.S)
print(m.group(0)[:3000])
"
```

This also tells you what page builder/theme is in play — class names like
`et_pb_*` / `et-menu-nav` mean Divi, `elementor-*` means Elementor. That
matters a lot for Step 4.

### Get brand tokens (colors, fonts, logo)

Screenshot the homepage (a headless browser tool, or just open it), then
confirm exact values with computed styles rather than eyeballing a
screenshot:

```js
// evaluate in-page
const h1 = document.querySelector('h1');
getComputedStyle(h1).color            // -> "rgb(0, 70, 127)" -> #00467F
getComputedStyle(document.body).fontFamily
```

Grab the actual logo file (view-source or Network tab for the `<img>` in
the header) and download it — don't recreate a wordmark by hand.

### Get contact info / footer details

`grep` the downloaded homepage HTML for `tel:`, an address pattern, and
social links (`facebook.com/`, `instagram.com/`, etc.) — these almost
always live in a footer widget that a page-content API won't give you, but
they're static and only need scraping once (they become the `site` global
in `database.yml`, not per-page content).

---

## 2. Scaffold the theme

```bash
bundle exec rake "create_theme[my_theme]"
```

(zsh users: quote it, or you'll hit a glob error.) See
`docs/CREATING_THEMES.md` for what this creates. Repeat once per site
you're cloning (e.g. two themes for two related sites).

---

## 3. Content pipeline: pulling and cleaning real content

This is the part worth the most care. `scripts/clone_wordpress_site.rb` in
this repo is a working reference implementation — copy its `CONFIGS` entry
pattern for a new site rather than starting from scratch. The rest of this
section explains *why* it's built the way it is, so you can adapt it.

### 3.1 The page-builder shortcode trap

**Always check this before writing a scraper.** Fetch one page's rendered
content from the REST API:

```bash
curl -s "https://example.com/wp-json/wp/v2/pages/19?_fields=content" | python3 -m json.tool
```

If `content.rendered` contains actual HTML (`<p>`, `<h2>`, etc.), you're
fine — use it directly, one HTTP request per entry.

If instead it contains literal bracketed text like
`[et_pb_section fb_built="1"][et_pb_row]...`, the page builder's shortcode
renderer isn't hooked into the REST controller's content filter — you're
looking at unprocessed Divi/Elementor shortcodes, not HTML. This is common
with Divi specifically. In this case you **must** fetch the site's live
rendered URL instead and extract just that entry's content out of the full
page (which also has header/nav/footer/other-post-cards you don't want).

WordPress core always wraps the single content entity in
`<article id="post-{ID}">` (via `post_class()`), and that ID is unique
even though the same page might have *other* nested `<article>` elements
(a blog feed module, related-posts widget). So:

```ruby
doc = Nokogiri::HTML(fetch(page_url))
content_html = doc.at_css("article#post-#{page_id}").inner_html
```

reliably isolates the real content regardless of what else is on the page.
This costs one extra HTTP request per entry (fetch the live page instead
of / in addition to the API), which is why `fetch_live_content` in the
reference script is written as a fallback path you turn on rather than
the default.

### 3.2 Cleaning page-builder markup down to semantic HTML

Divi/Elementor output is deeply nested wrapper-div soup
(`et_pb_section > et_pb_row > et_pb_column > et_pb_module > ...`) with
inline styles and builder-specific classes. Don't try to preserve this —
recursively **unwrap** anything that isn't a real content tag, keeping
only a safe allowlist:

- **Block tags** kept as-is: `h1`-`h6`, `p`, `ul`/`ol`/`li`, `blockquote`,
  basic table tags.
- **Inline tags** kept as-is: `strong`, `b`, `em`, `i`, `a`, `img`, `br`,
  `hr`.
- **Everything else** (`div`, `span`, `section`, `article`, `figure`...):
  discard the tag, keep its (recursively cleaned) children.
- **Dropped entirely**: `script`, `style`, `noscript`, `iframe`, `svg`,
  `form`, `button`, and form-input tags — none of these survive migration
  usefully; forms get rebuilt properly in Liquid (`{% form_for %}`) later.

Do this with a real HTML parser (Nokogiri), not regex.

Two gotchas that only show up once you look at real output:

- **Icon-font glyphs.** Divi's icon modules (`class="et-pb-icon"`) render
  a font-ligature character in the Unicode Private Use Area
  (`U+E000`-`U+F8FF`) that displays as a tiny icon glyph *with the site's
  icon font loaded*, and as an empty/tofu box without it. Detect and drop
  these — checking `class` for known icon-wrapper names, and as a
  belt-and-suspenders check, dropping any text run made entirely of PUA
  codepoints.
- **Empty leftover tags.** Once you strip icon glyphs and drop `<button>`
  wrappers, you're often left with an `<a>` or `<h4>` that no longer has
  any text or image content. Drop empty block/inline elements after
  cleaning, or they leave dead whitespace in the output.

### 3.3 Images: real src, download, and sane sizing

**Finding the real URL.** Perf plugins (WP Rocket, etc.) commonly rewrite
`<img src>` to a blank placeholder and stash the real URL in
`data-lazy-src`/`data-src` (or `data-lazy-srcset`/`data-src-set` for
responsive images — pick the widest candidate). Check `data-*` attributes
before falling back to `src`.

**Small icons vs. real photos.** If you blindly apply `class="w-full"` to
every scraped `<img>`, a 100×98px decorative icon gets stretched to fill
an entire content column — it looks broken. Most builders preserve the
original `width`/`height` attributes even through lazy-load rewriting; use
them to branch: small (`width <= ~160`) gets a fixed small-icon treatment
(`h-16 w-16 object-contain`, centered), everything else gets
`max-w-full h-auto` (never force `w-full` — let real photos size
naturally instead of stretching).

**Downloading.** Resolve relative URLs against the site's own base URL,
download once per unique URL (cache in-memory during a run), and write
into `themes/{THEME}/assets/images/`. Liquiditor serves
`themes/{THEME}/assets/` at the site root, so an image at
`assets/images/foo.jpg` is reachable at `/images/foo.jpg` — reference it
directly in body HTML (`<img src="/images/foo.jpg">`), no `asset_url`
filter needed for embedded content images (that filter is for
template-referenced assets like the logo).

**Rewriting internal links.** While you're walking `<a href>`, rewrite any
href that starts with the site's own base URL down to a bare relative path
(`https://example.com/about-us/` → `/about-us`) so in-content links keep
working once the domain changes. Leave everything else (external links,
links to a genuinely separate related site) alone.

### 3.4 Routing must match the site's real permalink structure

Don't invent a nested URL scheme (`/service-areas/mclean`) unless the
source site actually uses one. **Check the `link` field WordPress gives
you for every page** — in practice, default WordPress permalinks are flat
and root-level for every page regardless of your own mental model of its
"section" (`example.com/mclean/`, not `example.com/service-areas/mclean/`).
Since your internal-link rewriter (3.3) already produces bare root-relative
paths matching those real permalinks, your own routing table must also be
root-level for every entry — otherwise every in-content link the rewriter
touched points at a path nothing serves. Group pages into collections
(`location`, `community`, `post`, ...) for template/data purposes all you
want; the URL itself should still be root-level per entry, with the
collection's "index" page (e.g. `/service-areas`, `/resources`) as the only
place a prefix segment shows up.

If in doubt: after generating `content_paths`, count how many you expected
vs. how many keys actually exist in the hash — a silent collision (two
entries computed the same path) will show up as a smaller-than-expected
count.

### 3.5 Excerpts, categories, dates

Don't trust WordPress's own auto-generated excerpt field if you hit the
shortcode trap (3.1) — it's derived from the same raw, un-rendered content
and will contain shortcode fragments. Generate your own excerpt from the
*cleaned* body text instead (`plain_text(cleaned_html)[0, 300]`).
Categories/tags and `published_at` dates are plain taxonomy/meta data, not
rendered content, so the REST API's values for those are reliable even
when `content.rendered` isn't.

---

## 4. Author `database.yml` and import

Everything scraped feeds into one `themes/{THEME}/database.yml` per theme:
`content_paths` (path → collection/entry/template/layout), a `site`
global, `navigation`, `forms`, and one array per collection (`page`,
`post`, plus whatever repeating collections this site has). See
`docs/AIROGEL_CMS_IMPORT_GUIDE.md` and `Rakefile`'s `import_yaml` task for
the exact schema.

`site`, `navigation`, and `forms` are hand-authored from your Step 1 recon
(brand tokens, real nav, real contact info) — they're small and
site-specific enough that scraping them isn't worth the effort. Everything
else is generated by the script.

```bash
bundle exec rake "import_yaml[my_theme]"
```

is idempotent — safe to re-run every time you regenerate `database.yml`.

**One hand-edit worth doing:** if a homepage's real content starts with
the same hero headline/CTA you're about to hand-build a bespoke Tailwind
hero section for (very common), trim that duplicate lead-in out of the
scraped body once, so the generic prose section below your hero doesn't
repeat it. Find a stable marker string (the last link/element of the
lead-in) and slice the body string after it.

---

## 5. Build templates

- `theme.liquid` + `header.liquid`/`footer.liquid` partials: hand-built
  once per theme, matching the real brand tokens from Step 1 (colors,
  font, logo, nav structure, social links, footer contact info). This is
  the highest-leverage design work — every page inherits it.
- `index.liquid` (home): usually worth a bespoke hero section (real
  headline, real hero photo, real CTA buttons) followed by the rest of the
  scraped body in a `prose`-styled container.
- `page.liquid`: one generic template — a colored title band + a
  `prose prose-headings:text-{brand} ...` container around `{{ page.body }}`
  — covers the majority of one-off marketing pages. Tailwind's
  `@tailwindcss/typography` plugin (already in the default theme
  `package.json`) does most of the visual work here: clean semantic HTML
  in, well-typeset content out, no per-page hand styling needed.
- One template pair per repeating collection: `{collection}.liquid` (a
  single entry) and `{collection}-index.liquid` (the listing page, using
  `{% for entry in {collection}.entries %}` or `{% paginate %}`).
- `contact.liquid` / any other form page: use `{% form_for form: "..." %}`
  per `docs/THEME_DOCUMENTATION.md`'s forms section. `{% cms_scripts %}`
  must be in the layout for these to work.

Match "clean rebuild" to what it should mean: real copy, real images, real
navigation, real brand — assembled with normal Tailwind/Liquid patterns,
not literally hand-copying the source site's builder markup.

---

## 6. Build assets and preview locally

```bash
cd themes/my_theme
yarn install
npx @tailwindcss/cli -i ./css/application.tailwind.css -o ./assets/application.css --minify
npx esbuild js/*.* --bundle --format=iife --outdir=assets --public-path=/ --minify
cd ../..
THEME=my_theme ./bin/dev
```

### If `./bin/dev` / the Sinatra server crashes on boot with `pi: No such file or directory`

Liquiditor's floating chat widget is powered by a `pi` CLI binary that the
server spawns unconditionally on boot (`PiSessionManager` → `PiDaemon`).
If you're previewing in an environment that doesn't have that binary
installed, the whole server fails to start — not just the chat widget.
Since it just needs *something* readable on stdin to stay alive (it
communicates over JSON-lines RPC), a no-op stub unblocks local preview
without touching `liquiditor.rb`:

```sh
#!/bin/sh
exec cat > /dev/null
```

Save that as an executable file named `pi` somewhere, then prepend its
directory to `PATH` before starting the server:

```bash
PATH="/path/to/stub/dir:$PATH" THEME=my_theme bundle exec ruby liquiditor.rb -p 4567
```

The chat widget itself just won't respond — fine for a content/visual
preview, not fine for actually testing the chat feature.

Also make sure `THEME=` is set **in the same command** that launches the
process (an exported/sourced `.env_vars` in a different shell won't reach
a background `nohup` invocation) — a silent fallback to the (nonexistent)
`default` theme shows up as a `SQLite3::CantOpenException` on the first
request, not as a clear "theme not set" error.

---

## 7. Visual QA against the live site

Open both the clone and the live original side by side (or screenshot
both) for: the homepage, one page of each template type, the
collection-index page, and a mobile viewport width. Look for: brand color
accuracy, font, image stretching (the small-icon-vs-photo distinction from
3.3 is the most common visible bug), broken internal links (routing
mismatches from 3.4), and any leftover icon-font tofu glyphs (3.2).

---

## 8. Before committing: check image weight

Real-site clones pull in a lot of full-resolution photography — this is
often the single biggest avoidable bloat in the repo. Two cheap passes,
in order:

```bash
# 1. Remove byte-identical duplicate downloads (common — the same image
#    referenced via more than one URL, or re-scraped across separate runs)
ruby scripts/dedupe_theme_images.rb themes/my_theme

# 2. Resize anything oversized, recompress, and convert large photo-PNGs
#    (WordPress media libraries routinely save photos as PNG, which is
#    much less efficient than JPEG for photographic content) to JPEG
ruby scripts/downscale_theme_images.rb themes/my_theme

# both scripts rewrite themes/my_theme/database.yml in place when they
# rename/convert a file — re-import afterward:
bundle exec rake "import_yaml[my_theme]"
```

On one real site clone this took the combined image weight from ~180MB
down to ~20MB with no visible quality loss (dedup alone recovered ~90MB of
accidental duplicate downloads) — it's routinely worth running both passes.

---

## 9. Going live (optional next step)

Everything above is local-only (`database.yml` → SQLite, previewed via
`bin/dev`). To actually publish to an Airogel CMS account:

```bash
bin/airogelcms my_theme register --name="..." --email=... --password=... --account_name="..."
# paste the printed AIROGEL_API_URL / AIROGEL_ACCOUNT_ID / AIROGEL_API_KEY into themes/my_theme/.env
bin/airogelcms my_theme list_plans
bin/airogelcms my_theme subscription_checkout --plan=plan_xxx   # pay via the printed Stripe URL
bin/airogelcms my_theme upload_templates
bin/airogelcms my_theme upload_assets
```

Content (collections/entries/globals/navigation) has to be pushed
separately via `bin/airogelcms` CRUD commands (`create_blueprint`,
`create_collection`, `create_entry`, ...) — `upload_templates`/
`upload_assets` only push template and asset *files*, never database
content. See `docs/AIROGEL_CMS_IMPORT_GUIDE.md` for the full command
reference and required order of operations.

---

## What this process deliberately does not do

- Doesn't require or use admin/backend access to the source site — public
  URLs and the public REST API only.
- Doesn't reproduce dynamic backend behavior (real form submission/email
  delivery, search, account logins) — forms are rebuilt to submit into
  Liquiditor's own form system, not the original site's backend.
- Doesn't guarantee pixel-perfect fidelity to the original builder's exact
  spacing/breakpoints — it reproduces the real content faithfully inside a
  clean, independent Tailwind design system matching the brand.
- Doesn't clone content behind auth, paywalls, or otherwise non-public.
