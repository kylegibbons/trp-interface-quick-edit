import 'external_navigation_stub.dart'
    if (dart.library.js_interop) 'external_navigation_web.dart'
    as implementation;

/// Navigates the current page to a same-origin path (e.g. `/signin`).
void navigateToPath(String path) => implementation.navigateToPath(path);

/// Opens an external URL in a new browser tab.
void openExternalUrl(String url) => implementation.openExternalUrl(url);
