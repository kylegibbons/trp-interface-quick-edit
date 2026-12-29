import 'dart:js_interop';

@JS('location')
external _Location get _location;

extension type _Location._(JSObject _) implements JSObject {
  external void assign(JSString url);
}

@JS('open')
external JSAny? _openWindow(JSString url, JSString target, JSString features);

void navigateToPath(String path) {
  _location.assign(path.toJS);
}

void openExternalUrl(String url) {
  _openWindow(url.toJS, '_blank'.toJS, 'noopener,noreferrer'.toJS);
}
