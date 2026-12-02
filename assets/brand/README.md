Brand image assets used by the Flutter app:

- `microcare-logo.png` — the supplied horizontal wordmark, converted from its WebP source.
- `microcare-mark.png` — square crop of the house-and-wrench mark on the brand navy, used for launcher icons and splash screens.

Regenerate platform images after changing either asset:

```sh
flutter pub get
dart run flutter_launcher_icons
dart run flutter_native_splash:create
```
