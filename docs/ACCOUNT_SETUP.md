# Connect a theme to a CMS account

Run CLI commands from the Liquiditor directory. A scaffold created with `bundle exec rake 'create_theme[my_theme]'` contains a theme `.env` with placeholders.

## Connecting an existing account

Set these values in `themes/my_theme/.env` using the intended API host, the account's prefixed ID, and a token for a user with access to it.

```dotenv
AIROGEL_API_URL=https://api.airogelcms.com
AIROGEL_ACCOUNT_ID=acct_example
AIROGEL_API_KEY=your-token
```

Run `bin/airogelcms my_theme list_accounts` and check that the desired account appears. Use `download_theme` to bring its templates, content, and assets into a new local theme. A download can overwrite local work.

## Registering a new account

`register` creates a user, account, and API token in an unauthenticated request. Pass the intended API host explicitly. The default is production.

```sh
bin/airogelcms my_theme register --api_url="$CMS_API_URL" \
  --name="$STAFF_NAME" --email="$STAFF_EMAIL" --password="$STAFF_PASSWORD" \
  --account_name="Example site"
```

Set `AIROGEL_API_URL` to the host you actually used and copy the returned account ID and token into the theme's `.env`. Store the token privately. API registration may be disabled on the target environment. For an additional account owned by an existing user, use `create_account --name="Example site"` with that user's credentials, then select the returned ID in the intended theme.

## Subscription checkout

```sh
bin/airogelcms my_theme list_plans
bin/airogelcms my_theme subscription_checkout --plan="$PLAN_ID"
```

Open the returned checkout URL and complete payment in the browser. Run `bin/airogelcms my_theme subscription_status` to confirm activation. Prices and available plans come from the target environment. [Theme creation](CREATING_THEMES.md)
