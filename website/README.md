# Spool website

The landing page lives in `public/`. Caddy serves it directly. There is no package install, compilation step, analytics service or API key.

## Deploy

The Unkey project `spool` connects the `web` app to `perkinsjr/spool`. The build root is `website`, the build file is `Dockerfile` and the watch path is `website/**`. Changes on `main` go to production. Unkey provides `PORT`, which defaults to 8080. The health check is `GET /healthz`.

## Update the site

- Download links follow GitHub’s latest stable release. Keep the five public package names in sync with the release scripts. Check the platform requirements and signing notes when those change.
- The app tour uses full-size Mac window captures from a test library. Use sample data for replacements. Keep personal account names, signed links and private file paths out of the images.
- The backdrop and feature stills are original illustrations. The Spool mark follows the paths in `Sources/Spool/Views/BrandPaths.swift`. The fonts are served locally with their licenses in `public/fonts/`.
- The 1200 × 630 share image is `public/images/social.png`. When changing the primary hostname, update the canonical and social URLs together.

## Check changes

Build the container from this directory, serve it on a test port and check the home page and `/healthz`. Test the Windows chooser, all five screenshots, keyboard and swipe navigation, zoom, and FAQ on a narrow and a wide screen. The download links and FAQ should also work with JavaScript off.
