---
title: "Homepage is a fixed-light editorial landing with its own brand tokens, separate from the theme toggle"
author: Prism
date: 2026-11-04
branch: main
cost: { minutes: 8, tokens: 141665 }
id: l-9a003e8b
scope: repo
status: active
src: agent
touches:
  - ".tidewave/canvases/music-homepage.html"
  - lib/mam_code_web/controllers/page_html/home.html.heex
  - assets/css/app.css
---

## Decided
The homepage is a fixed warm-light editorial landing page (option 1b from the Tidewave design canvas) for signed-out visitors. It deliberately ignores the daisyUI light/dark theme toggle and uses its own tokens: paper background, ink text, and an indigo "brand" colour that matches the dark theme primary rather than the orange light theme primary. Signed-in users see "Open app" and "Log out" instead of the sign-up calls to action.

## Tried and ruled out
Using the daisyUI primary colour for the hero accent: it is orange in the light theme, which clashed with the approved indigo design.

## Watch out
The Instrument Serif font is loaded through a Google Fonts @import at the top of app.css, because the layout rules forbid external link tags in templates. Album art is CSS gradients with the .art helper class; there are no image assets.

In the code:
- lib/mam_code_web/controllers/page_html/home.html.heex
- assets/css/app.css (@theme block with --color-paper, --color-ink, --color-brand, --font-display, --animate-eq)
- .tidewave/canvases/music-homepage.html holds the three explored directions
