import 'dart:io';
import 'dart:isolate';
import 'dart:ui' show AppExitResponse, AppExitType;

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// Called only after ClientUpdates has reverified the package.
Future<void> installLinuxUpdate(File package) async {
  if (!Platform.isLinux) throw UnsupportedError('Linux only');
  try {
    await LinuxUpdater(
      executable: Platform.resolvedExecutable,
      run: Process.run,
      restart: _restart,
    ).install(package);
  } on UnsupportedError {
    rethrow;
  } on PlatformException catch (error) {
    if (error.code == 'cancelled') rethrow;
    throw StateError('Linux update failed');
  } catch (_) {
    // Keep local paths and package manager diagnostics out of the UI.
    throw StateError('Linux update failed');
  }
}

// Only dpkg is elevated. Wait as the desktop user, including when GTK takes
// time to tear down its single-instance registration. Never launch on timeout.
Future<void> _restart(String executable, Directory? work) async {
  final waiter = await Process.start('/bin/sh', [
    '-c',
    r'''
count=0
while kill -0 "$1" 2>/dev/null; do
  count=$((count+1))
  [ "$count" -lt 1200 ] || exit 1
  /bin/sleep 0.1 || exit 1
done
# A required quit can end the process before Dart's finally runs.
if [ -n "$3" ]; then
  /bin/rm -f -- "$3"/old-*
  /bin/rmdir -- "$3"
fi
exec "$2"
''',
    'baoclient-restart',
    '$pid',
    executable,
    work?.path ?? '',
  ], mode: ProcessStartMode.detached);
  try {
    // Flutter Linux calls g_application_quit, bypassing close-to-tray.
    final response = await ServicesBinding.instance.exitApplication(
      AppExitType.required,
    );
    if (response == AppExitResponse.cancel) throw StateError('Quit failed');
  } catch (_) {
    waiter.kill();
    rethrow;
  }
}

@visibleForTesting
class LinuxUpdater {
  LinuxUpdater({
    required this.executable,
    required this.run,
    required this.restart,
  });

  final String executable;
  final Future<ProcessResult> Function(String, List<String>) run;
  final Future<void> Function(String, Directory?) restart;

  Future<void> install(File package) async {
    if (executable == '/opt/baoclient/BaoClient') {
      if (!package.path.endsWith('.deb')) throw const FormatException();
      final status = await run('/usr/bin/dpkg-query', [
        '-W',
        r'-f=${Status}',
        'baoclient',
      ]);
      if (status.exitCode != 0 || status.stdout != 'install ok installed') {
        throw UnsupportedError('Manual installation required');
      }
      final result = await run('/usr/bin/pkexec', [
        '--disable-internal-agent',
        '/usr/bin/dpkg',
        '-i',
        package.absolute.path,
      ]);
      if (result.exitCode == 126) throw PlatformException(code: 'cancelled');
      if (result.exitCode != 0) throw StateError('Installation failed');
      await restart(executable, null);
      return;
    }

    final root = File(executable).parent;
    if (!package.path.endsWith('.tar.gz') ||
        p.basename(executable) != 'BaoClient' ||
        root.path == root.parent.path ||
        root.path == Platform.environment['HOME'] ||
        RegExp(r'^/(usr|lib|bin|sbin|etc|var|boot|sys|proc|dev)(/|$)')
            .hasMatch(root.path) ||
        (Platform.isLinux && (root.statSync().mode & 2) != 0)) {
      throw UnsupportedError('Manual installation required');
    }
    final work = await root.createTemp('.baoclient-update-');
    final undo = <void Function()>[];
    try {
      final files = await Isolate.run(() => _stage(package, work));
      final executableFile = p.join(
        work.path,
        'new-${files.indexOf('BaoClient')}',
      );
      if ((await run('/bin/chmod', ['755', executableFile])).exitCode != 0) {
        throw StateError('Cannot set executable permissions');
      }
      _replace(root, work, files, undo);
      await restart(executable, work);
      undo.clear();
    } catch (_) {
      var restored = true;
      for (final restore in undo.reversed) {
        try {
          restore();
        } on FileSystemException {
          restored = false;
        }
      }
      if (restored) undo.clear();
      rethrow;
    } finally {
      // If rollback itself fails, keep the original files for recovery.
      if (undo.isEmpty) await work.delete(recursive: true);
    }
  }
}

const _required = {
  'BaoClient',
  'lib/libapp.so',
  'lib/libflutter_linux_gtk.so',
  'lib/libbao_iroh.so',
  'data/icudtl.dat',
  'LICENSE',
};

// Decode off the UI isolate. Use a bounded disk-backed tar and inspect the raw
// headers so links, devices and duplicate names cannot become ordinary files.
List<String> _stage(File package, Directory work) {
  final tar = File(p.join(work.path, 'bundle.tar'));
  final input = InputFileStream(package.path);
  try {
    final output = OutputFileStream(tar.path);
    try {
      GZipDecoder().decodeStream(
        input,
        output,
        verify: true,
        maxOutputSize: 1 << 30,
      );
    } finally {
      output.closeSync();
    }
  } finally {
    input.closeSync();
  }
  final stream = InputFileStream(tar.path);
  final files = <String>[];
  try {
    final decoder = TarDecoder()..decodeStream(stream, verify: true);
    final seen = <String>{};
    for (final entry in decoder.files) {
      final directory = entry.typeFlag == TarFile.directory;
      if (directory && (entry.filename == './' || entry.filename == '.')) {
        continue;
      }
      var name = entry.filename.replaceFirst(RegExp(r'^\./'), '');
      if (directory && name.endsWith('/')) {
        name = name.substring(0, name.length - 1);
      }
      final parts = name.split('/');
      final tree = parts.first == 'lib' || parts.first == 'data';
      if (!(tree
              ? directory || parts.length > 1
              : !directory && (name == 'BaoClient' || name == 'LICENSE')) ||
          parts.any((part) => part.isEmpty || part == '.' || part == '..') ||
          name.contains(RegExp(r'[\\:\x00-\x1f]')) ||
          !seen.add(name) ||
          (!directory && entry.typeFlag != TarFile.normalFile) ||
          entry.sparse != null ||
          (entry.nameOfLinkedFile?.isNotEmpty ?? false)) {
        throw const FormatException('Unexpected archive entry');
      }
      if (directory) continue;
      if (_required.contains(name) && entry.fileSize == 0) {
        throw const FormatException();
      }
      // Flat staging keeps archive paths away from the filesystem and leaves
      // only old-* backups for the detached waiter to clean up after quit.
      final file = File(p.join(work.path, 'new-${files.length}'));
      final output = OutputFileStream(file.path);
      try {
        output.writeStream(entry.rawContent!);
      } finally {
        output.closeSync();
      }
      if (file.lengthSync() != entry.fileSize) throw const FormatException();
      files.add(name);
    }
    if (!files.toSet().containsAll(_required)) {
      throw const FormatException('Incomplete bundle');
    }
  } finally {
    stream.closeSync();
  }
  tar.deleteSync();
  return files;
}

// Swap only files shipped by this release. Never recursively move or delete
// existing lib/data directories, which can also contain unrelated user files.
void _replace(
  Directory root,
  Directory work,
  List<String> files,
  List<void Function()> undo,
) {
  final missing = <String>{};
  final existing = <String>{};
  for (final name in files) {
    var path = root.path;
    final parts = name.split('/');
    for (final part in parts.take(parts.length - 1)) {
      path = p.join(path, part);
      final type = FileSystemEntity.typeSync(path, followLinks: false);
      if (type == FileSystemEntityType.notFound) {
        missing.add(path);
      } else if (type != FileSystemEntityType.directory ||
          (Platform.isLinux && (Directory(path).statSync().mode & 2) != 0)) {
        throw UnsupportedError('Unsafe installation directory');
      }
    }
    final type = FileSystemEntity.typeSync(
      p.join(path, parts.last),
      followLinks: false,
    );
    if (type == FileSystemEntityType.file) {
      existing.add(name);
    } else if (type != FileSystemEntityType.notFound) {
      throw UnsupportedError('Unsafe installation target');
    }
  }
  if (!existing.containsAll(_required)) {
    throw UnsupportedError('Unrecognized installation');
  }
  for (final path in missing) {
    final directory = Directory(path)..createSync();
    undo.add(() => directory.deleteSync());
  }
  for (final (index, name) in files.indexed) {
    final target = File(p.join(root.path, name));
    if (existing.contains(name)) {
      final backup = target.renameSync(p.join(work.path, 'old-$index'));
      undo.add(() => backup.renameSync(target.path));
    }
    File(p.join(work.path, 'new-$index')).renameSync(target.path);
    if (!existing.contains(name)) undo.add(target.deleteSync);
  }
}
