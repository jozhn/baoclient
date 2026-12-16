import 'dart:io';

import 'package:archive/archive.dart';
import 'package:baoclient/linux_update.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const _bundle = [
  'BaoClient',
  'lib/libapp.so',
  'lib/libflutter_linux_gtk.so',
  'lib/libbao_iroh.so',
  'data/icudtl.dat',
  'LICENSE',
];

void main() {
  const installed = '/opt/baoclient/BaoClient';
  late Directory temp;
  late Directory root;
  late File package;
  late LinuxUpdater updater;
  late List<String> restarts;
  late List<List<String>> commands;
  late int exitCode;
  late bool failRestart;
  late bool installedDeb;
  File file(String name) => File(p.join(root.path, name));

  LinuxUpdater installer(String executable) => LinuxUpdater(
    executable: executable,
    run: (command, args) async {
      commands.add([command, ...args]);
      if (command == '/usr/bin/dpkg-query') {
        return ProcessResult(
          1,
          0,
          installedDeb ? 'install ok installed' : '',
          '',
        );
      }
      return ProcessResult(1, exitCode, '', '');
    },
    restart: (path, work) async {
      restarts.add(path);
      if (failRestart) throw StateError('restart failed');
    },
  );

  void bundle({ArchiveFile? extra, String? omit}) {
    final archive = Archive()
      ..add(ArchiveFile.directory('./'))
      ..add(ArchiveFile.directory('./lib/'))
      ..add(ArchiveFile.directory('./data/'));
    for (final name in [..._bundle, 'data/new/plugin']) {
      if (name == omit) continue;
      archive.add(
        ArchiveFile.string(name == 'LICENSE' ? name : './$name', 'new'),
      );
    }
    if (extra != null) archive.add(extra);
    package.writeAsBytesSync(gzip.encode(TarEncoder().encodeBytes(archive)));
  }

  void expectOriginal() {
    for (final name in _bundle) {
      expect(file(name).readAsStringSync(), 'old');
    }
    expect(Directory(p.join(root.path, 'data', 'new')).existsSync(), isFalse);
    expect(
      root.listSync().where(
        (f) => p.basename(f.path).startsWith('.baoclient-'),
      ),
      isEmpty,
    );
  }

  setUp(() {
    // macOS puts its temporary directory under /var, a protected Linux path.
    temp = Directory.current.createTempSync('linux update ');
    root = temp.createTempSync("BaoClient ' & ");
    package = File(p.join(temp.path, 'package.tar.gz'));
    commands = [];
    restarts = [];
    exitCode = 0;
    failRestart = false;
    installedDeb = true;
    updater = installer(file('BaoClient').path);
    for (final name in _bundle) {
      file(name)
        ..createSync(recursive: true)
        ..writeAsStringSync('old');
    }
  });
  tearDown(() => temp.deleteSync(recursive: true));

  test(
    'only dpkg runs via pkexec, with the absolute package as one argument',
    () async {
      final deb = File(p.join(temp.path, "Bao ' ; &.deb"));
      await installer(installed).install(deb);
      expect(commands, [
        ['/usr/bin/dpkg-query', '-W', r'-f=${Status}', 'baoclient'],
        [
          '/usr/bin/pkexec',
          '--disable-internal-agent',
          '/usr/bin/dpkg',
          '-i',
          deb.absolute.path,
        ],
      ]);
      expect(restarts, [installed]);
    },
  );

  test(
    'authorization refusal, install failure or unmanaged DEB keeps app open',
    () async {
      final deb = File('package.deb');
      final update = installer(installed);
      exitCode = 126;
      await expectLater(
        update.install(deb),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'cancelled'),
        ),
      );
      exitCode = 1;
      await expectLater(update.install(deb), throwsStateError);
      installedDeb = false;
      await expectLater(update.install(deb), throwsUnsupportedError);
      expect(commands.last.first, '/usr/bin/dpkg-query');
      expect(restarts, isEmpty);
    },
  );

  test(
    'portable replaces shipped files and preserves neighbors at every level',
    () async {
      bundle();
      for (final name in ['keep.txt', 'lib/custom.so', 'data/custom']) {
        file(name).writeAsStringSync('keep');
      }
      await updater.install(package);
      for (final name in [..._bundle, 'data/new/plugin']) {
        expect(file(name).readAsStringSync(), 'new');
      }
      for (final name in ['keep.txt', 'lib/custom.so', 'data/custom']) {
        expect(file(name).readAsStringSync(), 'keep');
      }
      expect(commands.single.take(2), ['/bin/chmod', '755']);
      expect(p.basename(commands.single.last), 'new-0');
      expect(restarts, [file('BaoClient').path]);
      expect(
        root.listSync().where(
          (f) => p.basename(f.path).startsWith('.baoclient-'),
        ),
        isEmpty,
      );
    },
  );

  test(
    'permission failure aborts and restart failure restores every file',
    () async {
      bundle();
      exitCode = 1;
      await expectLater(updater.install(package), throwsStateError);
      expectOriginal();
      expect(restarts, isEmpty);
      exitCode = 0;
      failRestart = true;
      await expectLater(updater.install(package), throwsStateError);
      expect(restarts, [file('BaoClient').path]);
      expectOriginal();
    },
  );

  test(
    'rejects links, aliases, paths outside bundle and incomplete packages',
    () async {
      for (final extra in [
        ArchiveFile.symlink('./data/link', '/tmp/link'),
        ArchiveFile.string('./lib/../../escape', 'bad'),
        ArchiveFile.string('/data/escape', 'bad'),
        ArchiveFile.string('config', 'bad'),
        ArchiveFile.string('BaoClient', 'duplicate'),
      ]) {
        bundle(extra: extra);
        await expectLater(updater.install(package), throwsFormatException);
        expectOriginal();
      }
      bundle(omit: 'lib/libapp.so');
      await expectLater(updater.install(package), throwsFormatException);
      expectOriginal();
      expect(restarts, isEmpty);
      expect(commands, isEmpty);
    },
  );

  test(
    'an existing directory at a file destination is never replaced',
    () async {
      bundle(extra: ArchiveFile.string('./data/personal', 'bad'));
      final note = file('data/personal/note')..createSync(recursive: true);
      await expectLater(updater.install(package), throwsUnsupportedError);
      expect(note.existsSync(), isTrue);
      expectOriginal();
      expect(restarts, isEmpty);
    },
  );

  test(
    'failed rename midway restores overwritten files and new directories',
    () async {
      bundle();
      final update = LinuxUpdater(
        executable: file('BaoClient').path,
        run: (command, args) async {
          // Simulate a staged file disappearing between validation and rename.
          File(p.join(p.dirname(args.last), 'new-${_bundle.length}'))
              .deleteSync();
          return ProcessResult(1, 0, '', '');
        },
        restart: (path, work) async => fail('Unexpected restart'),
      );
      await expectLater(
        update.install(package),
        throwsA(isA<FileSystemException>()),
      );
      expectOriginal();
    },
  );

  test('an existing symlink cannot redirect installation', () async {
    bundle();
    Link(file('data/new').path).createSync(temp.path);
    await expectLater(updater.install(package), throwsUnsupportedError);
    expect(File(p.join(temp.path, 'plugin')).existsSync(), isFalse);
    expect(restarts, isEmpty);
  }, skip: Platform.isWindows);
}
