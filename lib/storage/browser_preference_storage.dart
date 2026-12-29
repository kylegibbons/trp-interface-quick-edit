import 'dart:async';
import 'dart:js_interop';

import 'preferences.dart';

@JS('localStorage')
external _LocalStorage get _localStorage;

extension type _LocalStorage._(JSObject _) implements JSObject {
  external JSString? getItem(JSString key);
  external void setItem(JSString key, JSString value);
}

PreferenceStorage createPreferenceStorage() => BrowserPreferenceStorage();

/// Browser `localStorage` implementation. Reads happen during startup; writes
/// are deferred to a later event-loop turn so they do not block interaction.
class BrowserPreferenceStorage implements PreferenceStorage {
  @override
  String? readString(String key) {
    try {
      return _localStorage.getItem(key.toJS)?.toDart;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> writeString(String key, String value) {
    return Future<void>(() {
      try {
        _localStorage.setItem(key.toJS, value.toJS);
      } catch (_) {
        // Storage can be unavailable or full; browsing still works.
      }
    });
  }
}
