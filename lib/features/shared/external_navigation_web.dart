import 'dart:js_interop';

@JS('location')
external _Location get _location;

extension type _Location._(JSObject _) implements JSObject {
  external void assign(JSString url);
}

void navigateToPath(String path) {
  _location.assign(path.toJS);
}
