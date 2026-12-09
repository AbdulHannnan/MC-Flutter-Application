Brand image assets used by the Flutter app.

IMPORTANT: filenames here must stay **all-lowercase** and match the paths referenced
in code / pubspec.yaml exactly. macOS's filesystem is case-insensitive, so a
capitalised copy (e.g. `MicroCare-...png`) silently collides and then fails to load
on case-sensitive Android/iOS bundles.

Bundled assets (in `assets/brand/`, globbed by pubspec):
- `microcare-mark.png` — the square house-and-wrench mark on the brand navy. App
  launcher icon, the header brand chip (`BrandMark`), and the Android-12 native
  splash icon.
- `microcare-logo-horizontal.png` — the full horizontal MICROCARE logo with WHITE
  "MICRO" + strap-line, for a DARK field. Native pre-splash and the in-app welcome
  splash (both on navy).
- `microcare-logo-horizontal-light.png` — same logo, "MICRO" + strap-line recoloured
  to brand blue so the full logo reads on a LIGHT background. The auth/login screens
  (`BrandLogo`), shown bare with no backing.

Source art (kept for regeneration, in `assets/brand/source/`, NOT bundled):
- `MicroCare-logo.png` — the stacked logo lockup.

Regenerate platform images after changing any asset:

```sh
flutter pub get
dart run flutter_launcher_icons
dart run flutter_native_splash:create
```
