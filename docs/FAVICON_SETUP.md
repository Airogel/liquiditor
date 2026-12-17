# Theme favicons

On the CMS, `{{ content_for_header }}` generates a favicon link from the account avatar when available. For a site using this header, change the account avatar to update the generated favicon. Liquiditor's local header does not generate the production SEO markup.

For a layout that owns its head metadata, place the icon in the theme's `assets/` and reference it by its asset name.

```liquid
<link rel="icon" type="image/svg+xml" href="{{ 'icon.svg' | asset_url }}">
<link rel="apple-touch-icon" href="{{ 'apple-touch-icon.png' | asset_url }}">
```

Include only files shipped by the theme. If the layout also uses a web app manifest, verify its icon URLs against the published site, since relative URLs resolve against the served manifest URL. Publish the assets with the changed template and check the rendered head and image response.
