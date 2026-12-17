# Tailwind in Liquiditor themes

The scaffold uses Tailwind CSS v4. Change `css/application.tailwind.css` or the Liquid templates and let the theme's `css` watcher rebuild `assets/application.css`. The layout must link the built file.

```liquid
{{ 'application.css' | asset_url | stylesheet_tag }}
```

## Classes selected by content

Tailwind scans source files for complete class names. A class assembled from fragments, or stored only in a CMS field, can be missing from the built stylesheet. Map a field to complete literals in the template.

```liquid
{% if page.tone == 'dark' %}
  {% assign section_colors = 'bg-stone-900 text-white' %}
{% else %}
  {% assign section_colors = 'bg-white text-stone-900' %}
{% endif %}
<section class="{{ section_colors }}">{{ page.body }}</section>
```

For utilities supplied entirely by content, include the supported literals with `@source inline("…")` in the theme's input CSS or define a named CSS rule there. Verify the resulting styling in local preview. A template edited remotely cannot trigger a rebuild of local CSS. Publish the compiled stylesheet with the template when both change. [Theme builds](CREATING_THEMES.md)
