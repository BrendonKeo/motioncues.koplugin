# Publish Motion Cues

## First upload

1. Sign in to GitHub and create a new **public**, non-fork repository named
   **motioncues.koplugin**. The repository name and the topic below both match
   Storefront's discovery rules.
2. Upload the **contents of this source ZIP** into the repository root:
   README.md, CHANGELOG.md, RELEASING.md, .gitignore, motioncues.koplugin/,
   and tests/. Do not upload the source archive as a single file instead of
   extracting it.
3. In the repository's About section, add the topic **koreader-plugin** and
   description "Motion-responsive visual cues for Kobo Libra Colour and
   Clara Colour running KOReader."
4. Create a **published** GitHub release with the tag `v0.4.0` on the main branch.
   Use release title "Motion Cues v0.4.0" and the text in CHANGELOG.md.
   For default Storefront visibility, publish it as a regular release rather
   than a draft or a GitHub prerelease; keep the experimental disclaimer.
5. Upload the separately provided **motioncues.koplugin-v0.4.0.zip** release
   asset. Its archive root is motioncues.koplugin/, containing main.lua,
   _meta.lua, the rest of the Lua modules and phyphox-download.png.
6. Publish the release. Storefront's hosted catalog rebuilds periodically
   (normally hourly per its maintainer). Search "motioncues" in Storefront's
   Plugins section after a catalog refresh. Timing and discovery are not
   guaranteed; GitHub search indexing and cached catalogs can delay inclusion.

## Future releases

Update the plugin's version in motioncues.koplugin/_meta.lua and About text,
README and CHANGELOG. Run the included tests. Create an install ZIP containing
only the motioncues.koplugin directory, e.g.:

    zip -r motioncues.koplugin-v0.4.1.zip motioncues.koplugin

Publish a matching non-draft GitHub release with a version tag (e.g. v0.4.1)
and attach that ZIP.

## Notes

A public source repository is not automatically open source in the licensing
sense. The author has not yet chosen a license; select an appropriate license
on GitHub if you intend to grant reuse and redistribution rights.

Storefront references:
- https://github.com/ultimatejimmy/storefront.koplugin
- https://github.com/ultimatejimmy/storefront.koplugin/blob/main/tools/build_catalog.py

The catalog's current plugin queries include the koreader-plugin topic and
.koplugin in the repository name. Its current builder requires a usable
non-draft release or prerelease, and prefers release assets whose name includes
koplugin and ends with .zip.
