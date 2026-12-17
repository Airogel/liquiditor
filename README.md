# Liquiditor

Liquiditor is the Sinatra theme previewer for Airogel CMS. It renders Liquid against a per-theme SQLite cache, serves local assets, and reloads the browser when templates or built assets change. Run the commands below from `liquiditor/` using its own Gemfile. Select a project Ruby with the Bundler version listed at the end of Liquiditor's lockfile.

## Start a local theme

```sh
bundle install
INSTALL=true bundle exec rake 'create_theme[my_theme]'
bin/dev
```

Open `http://localhost:4567`. The scaffold creates templates, sample content, frontend source, and `themes/my_theme/.env`. It selects the theme in `.env_vars`. For an existing theme, select it there, run `yarn install` in its directory, then run `bin/dev` from Liquiditor. Install the `foreman` and `pi` executables on your PATH. Foreman starts Puma and the asset watchers. The web process launches `pi --mode rpc` at boot for the chat widget.

| Theme path | Purpose |
| --- | --- |
| `templates/*.liquid` | Layouts, pages, and partials |
| `css/` and `js/` | Tailwind input, JS entry point, and Stimulus controllers |
| `assets/` | Compiled CSS and JS, images, and other uploadable files |
| `database.yml` and `database.sqlite3` | Downloaded content export and local preview cache |
| `docs/liquid_tags.md` | Generated handle and field reference for this theme |
| `.inspirations/` | User-provided reference material |

## Connect to a CMS account

Set `AIROGEL_API_URL`, `AIROGEL_ACCOUNT_ID`, and `AIROGEL_API_KEY` in the theme's `.env`. Use an API base URL such as `https://api.airogelcms.com` without `/v1`. For registration and checkout, see [Account setup](docs/ACCOUNT_SETUP.md).

| Command after `bin/airogelcms my_theme` | Effect |
| --- | --- |
| `download_theme` | Download content, templates, and assets. Import the export and regenerate the Liquid reference. |
| `download_database` | Refresh content and the reference without replacing template or asset files. Add `--include-unpublished` to include drafts. |
| `list_entries --collection=page` | Read entries from the remote account. |
| `generate_liquid_docs` | Regenerate the local reference. |
| `upload_templates` or `upload_assets` | Send the corresponding files to the account. |
| `upload_theme` | Upload templates and assets together. |

Content CRUD commands write directly to the CMS. Refresh the cache after a remote content change. Confirm the theme, account, and API host before syncing. Preserve local edits before downloading. For a local import, `bundle exec rake 'import_yaml[my_theme]'` rebuilds cached content from the theme's `database.yml`.

## Theme guides

- [Creating themes](docs/CREATING_THEMES.md) and [theme documentation](docs/THEME_DOCUMENTATION.md)
- [Importing content](docs/AIROGEL_CMS_IMPORT_GUIDE.md), [cloning a live website](docs/CLONING_WEBSITES.md), and [using an offline backup](docs/IMPORTING_FROM_OFFLINE_BACKUPS.md)
- [Tailwind](docs/TAILWIND_HELP.md) and [favicons](docs/FAVICON_SETUP.md)
- [Differences from the Rails renderer](../docs/liquiditor-rendering-parity.md)

### Editor access

Start with `bin/dev` or Puma using `config.ru` so the access middleware wraps all routes and static assets. Standalone editing requires a direct loopback connection and localhost or a loopback Host header. Do not proxy a remote connection to this local interface.

For hosted Creator Mode, roll out the dashboard and Liquiditor together and replace existing warm and active instances. Check that the assigned VM has the unique per-instance API key and that the load balancer preserves the editor host and Origin. Anonymous GET / returns only a health message. The dashboard grants access for 60 seconds via an iframe fragment, exchanged for a two-hour host-only cookie. Reload the dashboard to renew access. The grant can be replayed until expiry. Closing the dashboard or changing membership does not revoke an existing editor cookie. Terminating the VM ends access. This flow assumes the dashboard and editor are on the same HTTPS site.
