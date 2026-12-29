import 'dart:convert';
import 'dart:io';

import 'package:trp_quick_edit/app/app_version.dart';

const String interfaceId = 'trp-quick-edit';
const String interfaceName = 'TRP Quick Edit';
const int interfaceApi = 1;
const String interfaceAccess = 'control';
const String interfaceDescription =
    'Browse recent calls and quickly edit unit names on Trunk Recorder Pro.';
const String interfaceLicense = 'MIT';
const String interfaceRepository =
    'https://github.com/kylegibbons/trp-interface-quick-edit';
const List<Map<String, String>> interfaceScreenshots = [
  {
    'path': 'screenshots/main.png',
    'caption': 'Recent calls with per-unit timelines and playback',
  },
  {
    'path': 'screenshots/units.png',
    'caption': 'All Units table with search, filters and sorting',
  },
  {
    'path': 'screenshots/editor.png',
    'caption': 'Editing a unit name in the All Units table',
  },
  {'path': 'screenshots/phone.png', 'caption': 'At phone width'},
];
const int maxScreenshotBytes = 2 * 1024 * 1024;

Future<void> main(List<String> arguments) async {
  final root = _findProjectRoot();
  _verifyScreenshotSources(Directory('${root.path}/web'));
  final flutter = Platform.environment['FLUTTER'] ?? 'flutter';
  final buildArguments = <String>[
    'build',
    'web',
    '--release',
    '--no-web-resources-cdn',
    '--pwa-strategy=none',
  ];

  stdout.writeln('> $flutter ${buildArguments.join(' ')}');
  final result = await Process.run(
    flutter,
    buildArguments,
    workingDirectory: root.path,
    runInShell: Platform.isWindows,
  );
  if (result.stdout is String && (result.stdout as String).isNotEmpty) {
    stdout.write(result.stdout);
  }
  if (result.stderr is String && (result.stderr as String).isNotEmpty) {
    stderr.write(result.stderr);
  }
  if (result.exitCode != 0) {
    stderr.writeln(
      'Flutter web build failed with exit code ${result.exitCode}.',
    );
    exit(result.exitCode);
  }

  final webOutput = Directory('${root.path}/build/web');
  if (!webOutput.existsSync()) {
    stderr.writeln('Expected build output at ${webOutput.path}.');
    exit(1);
  }

  final sourceBridge = File('${root.path}/web/bridge.js');
  if (!sourceBridge.existsSync()) {
    stderr.writeln('Missing ${sourceBridge.path}.');
    exit(1);
  }
  await sourceBridge.copy('${webOutput.path}/bridge.js');

  final screenshotsOutput = Directory('${webOutput.path}/screenshots');
  if (screenshotsOutput.existsSync()) {
    screenshotsOutput.deleteSync(recursive: true);
  }
  for (final screenshot in interfaceScreenshots) {
    final relativePath = screenshot['path']!;
    final source = File('${root.path}/web/$relativePath');
    final destination = File('${webOutput.path}/$relativePath');
    destination.parent.createSync(recursive: true);
    await source.copy(destination.path);
  }

  final interfaceJson = <String, Object>{
    'id': interfaceId,
    'name': interfaceName,
    'version': appVersion,
    'description': interfaceDescription,
    'api': interfaceApi,
    'access': interfaceAccess,
    'license': interfaceLicense,
    'homepage': interfaceRepository,
    'repository': interfaceRepository,
    'screenshots': interfaceScreenshots,
  };
  final interfaceFile = File('${webOutput.path}/interface.json');
  await interfaceFile.writeAsString(
    '${const JsonEncoder.withIndent('  ').convert(interfaceJson)}\n',
  );

  _verifyOutput(webOutput);
  stdout.writeln('Built interface at ${webOutput.path}');
}

Directory _findProjectRoot() {
  final starts = <Directory>[
    Directory.current,
    File.fromUri(Platform.script).parent,
  ];
  for (final start in starts) {
    var directory = start;
    while (true) {
      final pubspec = File('${directory.path}/pubspec.yaml');
      if (pubspec.existsSync()) {
        return directory;
      }
      final parent = directory.parent;
      if (parent.path == directory.path) {
        break;
      }
      directory = parent;
    }
  }
  return Directory.current;
}

void _verifyScreenshotSources(Directory webRoot) {
  final names = <String>{};
  for (final screenshot in interfaceScreenshots) {
    final path = screenshot['path']!;
    final parts = path.split('/');
    if (path.startsWith('/') ||
        path.contains('\\') ||
        parts.any((part) => part.isEmpty || part.startsWith('.'))) {
      throw StateError('Invalid screenshot path: $path');
    }
    final extension = parts.last.contains('.')
        ? parts.last.split('.').last.toLowerCase()
        : '';
    if (!const {'png', 'jpg', 'jpeg', 'webp'}.contains(extension)) {
      throw StateError('Unsupported screenshot image type: $path');
    }
    if (!names.add(parts.last)) {
      throw StateError('Duplicate screenshot file name: ${parts.last}');
    }
    final file = File('${webRoot.path}/$path');
    if (!file.existsSync()) {
      throw StateError(
        'Missing screenshot ${file.path}. Run tool/capture_screenshots.mjs.',
      );
    }
    if (file.lengthSync() > maxScreenshotBytes) {
      throw StateError('$path is larger than 2 MB.');
    }
  }
}

void _verifyOutput(Directory webOutput) {
  for (final reserved in <String>['api', 'calls']) {
    final reservedPath = '${webOutput.path}/$reserved';
    final type = FileSystemEntity.typeSync(reservedPath);
    if (type == FileSystemEntityType.notFound) {
      continue;
    }
    final entries = Directory(reservedPath).existsSync()
        ? Directory(reservedPath).listSync(recursive: true)
        : <FileSystemEntity>[File(reservedPath)];
    if (entries.isNotEmpty) {
      throw StateError(
        'The build placed files under the recorder reserved path "$reserved/": '
        '${entries.map((entry) => entry.path).join(', ')}',
      );
    }
  }

  final interfaceFile = File('${webOutput.path}/interface.json');
  if (!interfaceFile.existsSync()) {
    throw StateError('interface.json was not written.');
  }
  final decoded = jsonDecode(interfaceFile.readAsStringSync());
  if (decoded is! Map ||
      decoded['id'] != interfaceId ||
      decoded['name'] != interfaceName ||
      decoded['version'] != appVersion ||
      decoded['description'] != interfaceDescription ||
      decoded['api'] != interfaceApi ||
      decoded['access'] != interfaceAccess ||
      decoded['license'] != interfaceLicense ||
      decoded['homepage'] != interfaceRepository ||
      decoded['repository'] != interfaceRepository ||
      jsonEncode(decoded['screenshots']) != jsonEncode(interfaceScreenshots)) {
    throw StateError('interface.json has unexpected contents: $decoded');
  }
  for (final screenshot in interfaceScreenshots) {
    final path = screenshot['path']!;
    final file = File('${webOutput.path}/$path');
    if (!file.existsSync()) {
      throw StateError('Screenshot $path is missing from the build.');
    }
    if (file.lengthSync() > maxScreenshotBytes) {
      throw StateError('Screenshot $path is larger than 2 MB.');
    }
  }

  final bootstrap = File('${webOutput.path}/flutter_bootstrap.js');
  if (!bootstrap.existsSync()) {
    throw StateError('flutter_bootstrap.js is missing from the build.');
  }
  final bootstrapSource = bootstrap.readAsStringSync();
  if (!bootstrapSource.contains('canvasKitBaseUrl') ||
      !bootstrapSource.contains('fontFallbackBaseUrl')) {
    throw StateError(
      'flutter_bootstrap.js does not configure local renderer and fonts.',
    );
  }
  final loadCallStart = bootstrapSource.lastIndexOf('_flutter.loader.load(');
  if (loadCallStart < 0) {
    throw StateError('flutter_bootstrap.js does not load the Flutter app.');
  }
  final loadCall = bootstrapSource.substring(loadCallStart);
  if (loadCall.contains('serviceWorkerSettings')) {
    throw StateError('flutter_bootstrap.js still registers a service worker.');
  }

  final serviceWorker = File('${webOutput.path}/flutter_service_worker.js');
  if (serviceWorker.existsSync() && serviceWorker.lengthSync() != 0) {
    throw StateError(
      'flutter_service_worker.js is not empty; service worker is enabled.',
    );
  }

  final canvasKit = Directory('${webOutput.path}/canvaskit');
  if (!canvasKit.existsSync() ||
      canvasKit.listSync(recursive: true).whereType<File>().isEmpty) {
    throw StateError('Local CanvasKit assets are missing from the build.');
  }

  final fonts = Directory('${webOutput.path}/assets/fonts');
  if (!fonts.existsSync() ||
      fonts.listSync(recursive: true).whereType<File>().isEmpty) {
    throw StateError('Local font assets are missing from the build.');
  }
}
