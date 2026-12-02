Add the supplied Microcare image assets here:

- `microcare-logo.png` — horizontal wordmark used in the app and splash branding.
- `microcare-mark.png` — square mark used for the launcher icon and splash.

The app currently shows a text fallback until the wordmark is added. Run the icon
and splash generators after both image files are in place:

```sh
flutter pub get
dart run flutter_launcher_icons
dart run flutter_native_splash:create
```
