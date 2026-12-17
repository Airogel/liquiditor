# Create and build a theme

From the Liquiditor directory, install its bundle and scaffold a new theme.

```sh
bundle install
INSTALL=true bundle exec rake 'create_theme[my_theme]'
bin/dev
```

The task writes `THEME=my_theme` to `.env_vars`. It creates the starter layout, entry templates, seeded cache, CSS/JS sources, and a theme `package.json`. `INSTALL=true` also installs and builds the theme assets. The preview runs on port 4567.

## Existing themes

Set `THEME` in `.env_vars`, install dependencies in that theme directory, and restart `bin/dev`. To work from a remote site, set the [account credentials](ACCOUNT_SETUP.md) and use `bin/airogelcms my_theme download_theme` before making local changes. Include `--include-unpublished` if you need drafts.

## Build for publication

`bin/dev` watches CSS and JS. For a one-time build in a scaffolded theme, run these commands inside `themes/my_theme/`.

```sh
yarn install
yarn js
npx @tailwindcss/cli -i ./css/application.tailwind.css -o ./assets/application.css --minify
```

Use the theme's own scripts if it has a different build configuration. Check the resulting layout, links, and forms in the preview. Run `bin/airogelcms my_theme upload_theme` from Liquiditor when publication is requested. Content edits use the CLI's content actions. [Import guide](AIROGEL_CMS_IMPORT_GUIDE.md)
