import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;

class RustLinterService {
  static final RustLinterService instance = RustLinterService._();

  // Update this version when releasing new binaries
  static const String kPluginVersion = '1.0.0';

  RustLinterService._();

  String? _binaryPath;

  /// Ensures the binary is ready. Can be called at startup.
  Future<void> ensureInitialized() async {
    // We can just call the sync version which handles everything
    _getBinaryPathSync();
  }

  /// Synchronous analysis.
  /// Note: This spawns a new process for each file.
  List<dynamic> analyzeSync(String content) {
    final binary = _getBinaryPathSync();
    if (binary == null) return [];

    Directory? tempDir;
    try {
      tempDir = Directory.systemTemp.createTempSync('rust_lint_');
      final tempFile = File(p.join(tempDir.path, 'temp.dart'));
      tempFile.writeAsStringSync(content);

      final result = Process.runSync(
        binary,
        ['--path', tempFile.path, '--format', 'json'],
        stdoutEncoding: utf8,
      );

      if (result.exitCode == 0) {
        final output = result.stdout.toString();
        if (output.trim().isNotEmpty) {
          return jsonDecode(output) as List<dynamic>;
        }
      } else {
        // print("Linter failed: ${result.stderr}");
      }
    } catch (e) {
      // print("Linter execution error: $e");
    } finally {
      try {
        tempDir?.deleteSync(recursive: true);
      } catch (_) {}
    }

    return [];
  }

  /// Synchronous fix generation.
  Map<String, dynamic>? fixSync(String content, int offset, int length) {
    final binary = _getBinaryPathSync();
    if (binary == null) return null;

    Directory? tempDir;
    try {
      tempDir = Directory.systemTemp.createTempSync('rust_fix_');
      final tempFile = File(p.join(tempDir.path, 'temp.dart'));
      tempFile.writeAsStringSync(content);

      final result = Process.runSync(binary, [
        '--fix',
        '--path',
        tempFile.path,
        '--offset',
        '$offset',
        '--length',
        '$length',
        '--format',
        'json',
      ]);

      if (result.exitCode == 0) {
        final output = result.stdout.toString();
        if (output.trim().isNotEmpty) {
          return jsonDecode(output) as Map<String, dynamic>;
        }
      } else {
        // print("Rust fix failed: ${result.stderr}");
      }
    } catch (e) {
      // print("Error running Rust fix: $e");
    } finally {
      try {
        tempDir?.deleteSync(recursive: true);
      } catch (_) {}
    }

    return null;
  }

  String? _getBinaryPathSync() {
    if (_binaryPath != null && File(_binaryPath!).existsSync()) {
      return _binaryPath;
    }

    // 1. Check local development builds (priority for dev)
    final localPath = _findLocalBinary();
    if (localPath != null) {
      _binaryPath = localPath;
      return localPath;
    }

    // 2. Check cached binary in user home directory
    final cachePath = _getCachedBinaryPath();
    if (File(cachePath).existsSync()) {
      _binaryPath = cachePath;
      return cachePath;
    }

    // 3. Download if missing
    print('Native linter binary not found. Downloading...');
    if (_downloadBinarySync(cachePath)) {
      _binaryPath = cachePath;
      return cachePath;
    }

    return null;
  }

  String? _findLocalBinary() {
    final projectRoot = Directory.current.path;
    final candidates = [
      // If we are in "example" or nested
      p.join(projectRoot, '..', 'native_linter', 'target', 'release',
          'native_linter'),
      p.join(
          projectRoot, 'native_linter', 'target', 'release', 'native_linter'),
      p.join(projectRoot, '..', 'native_linter', 'target', 'debug',
          'native_linter'),
      p.join(projectRoot, 'native_linter', 'target', 'debug', 'native_linter'),
      // Windows extensions
      p.join(projectRoot, '..', 'native_linter', 'target', 'release',
          'native_linter.exe'),
      p.join(projectRoot, 'native_linter', 'target', 'release',
          'native_linter.exe'),
    ];

    for (final path in candidates) {
      if (File(path).existsSync()) return path;
    }
    return null;
  }

  String _getCachedBinaryPath() {
    String home;
    if (Platform.isWindows) {
      home = Platform.environment['USERPROFILE'] ?? '';
    } else {
      home = Platform.environment['HOME'] ?? '';
    }

    final dir =
        Directory(p.join(home, '.flutter_refactor_plugin', kPluginVersion));
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }

    String binaryName = 'native_linter';
    if (Platform.isWindows) binaryName += '.exe';

    return p.join(dir.path, binaryName);
  }

  bool _downloadBinarySync(String targetPath) {
    String os;
    String arch = 'x64'; // Default to x64

    if (Platform.isMacOS) {
      // Check for Apple Silicon
      final unameResult = Process.runSync('uname', ['-m']);
      if (unameResult.stdout.toString().trim() == 'arm64') {
        arch = 'arm64';
      }
      os = 'macos';
    } else if (Platform.isLinux) {
      os = 'linux';
    } else if (Platform.isWindows) {
      os = 'windows';
    } else {
      print('Unsupported platform: ${Platform.operatingSystem}');
      return false;
    }

    String assetName = 'native_linter-$os-$arch';
    if (Platform.isWindows) assetName += '.exe';

    final url =
        'https://github.com/ahmedmamdouh13/flutter_refactor_plugin/releases/download/v$kPluginVersion/$assetName';
    print('Downloading from $url to $targetPath');

    try {
      if (Platform.isWindows) {
        // Use PowerShell to download
        final result = Process.runSync('powershell', [
          '-Command',
          'Invoke-WebRequest -Uri "$url" -OutFile "$targetPath"'
        ]);
        if (result.exitCode != 0) {
          print('Download failed: ${result.stderr}');
          return false;
        }
      } else {
        // Use curl
        final result = Process.runSync('curl', [
          '-L', // Follow redirects
          '-o',
          targetPath,
          url
        ]);
        if (result.exitCode != 0) {
          print('Download failed: ${result.stderr}');
          return false;
        }
        // Make executable
        Process.runSync('chmod', ['+x', targetPath]);
      }

      return File(targetPath).existsSync();
    } catch (e) {
      print('Download error: $e');
      return false;
    }
  }
}
