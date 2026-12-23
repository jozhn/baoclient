// Materialize the pinned BaoCode packages and UI library outside the client.
// Run with the Dart SDK before flutter pub get. Only Git is required.
import 'dart:io';

const revision = '52e189750f92e9db5377a81851cc86b50282a4f2';
const remote = 'https://github.com/baocode-dev/baocode.git';

void main() {
  final root = File.fromUri(Platform.script).parent.parent;
  final cache = Directory('${root.path}/.build/bao')
    ..createSync(recursive: true);
  final patch = File.fromUri(Platform.script.resolve('baocode.patch'));
  final source =
      Directory('${root.path}/.git').existsSync() &&
          Process.runSync('git', [
                'cat-file',
                '-e',
                '$revision^{commit}',
              ], workingDirectory: root.path).exitCode ==
              0
      ? root.path
      : remote;
  void git(List<String> args) {
    final result = Process.runSync('git', args, workingDirectory: cache.path);
    if (result.exitCode != 0) {
      throw ProcessException(
        'git',
        args,
        result.stderr.toString(),
        result.exitCode,
      );
    }
  }

  if (!Directory('${cache.path}/.git').existsSync()) {
    git(['init', '-q']);
  }
  if (Process.runSync('git', [
        'cat-file',
        '-e',
        '$revision^{commit}',
      ], workingDirectory: cache.path).exitCode !=
      0) {
    git(['fetch', '--depth=1', '--no-tags', source, revision]);
  }
  git([
    'checkout',
    '--no-overlay',
    revision,
    '--',
    'lib',
    'assets',
    'packages',
    'windows/runner/clipboard_images.cpp',
    'windows/runner/clipboard_images.h',
    'windows/runner/drop_target.cpp',
    'windows/runner/drop_target.h',
    'pubspec.yaml',
    'LICENSE',
  ]);
  git(['apply', '--whitespace=nowarn', patch.absolute.path]);
  stdout.writeln('BaoCode $revision ready in ${cache.path}');
}
