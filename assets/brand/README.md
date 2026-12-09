Brand image assets used by the Flutter app:

- `microcare-mark.png` — the square house-and-wrench mark on the brand navy. Used
  for the app launcher icon, the app-bar / header brand chip (`BrandMark`), and the
  Android-12 native splash icon.
- `microcare-logo-horizontal.png` — the full horizontal MICROCARE logo (house mark +
  "MICROCARE" wordmark + company line), trimmed from the supplied source. Its
  "MICRO" text and strap-line are white, so it is meant for a DARK field. Used on the
  native pre-splash, the in-app welcome splash, and (framed on a navy card via
  `BrandLogo`) the auth screens.

Source art (not referenced directly by the app; kept for regeneration):
`MicroCare-logo-horizontal.png`, `MicroCare-logo.png`.

Regenerate platform images after changing any asset:

```sh
flutter pub get
dart run flutter_launcher_icons
dart run flutter_native_splash:create
```
