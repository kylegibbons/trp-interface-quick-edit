import 'browser_preference_storage_stub.dart'
    if (dart.library.js_interop) 'browser_preference_storage.dart'
    as implementation;
import 'preferences.dart';

/// Creates the browser `localStorage` store on the web and in-memory storage
/// elsewhere (for widget tests and non-browser targets).
PreferenceStorage createPreferenceStorage() =>
    implementation.createPreferenceStorage();
