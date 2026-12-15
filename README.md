# BaoClient

桌面端 BaoCode 远程控制器，支持 Windows、macOS 和 Linux。配对使用原版 BaoCode 的「设置 → 手机」。

[使用说明与构建步骤](controller/README.md)

控制器源码、测试和平台工程位于 controller。运行下列命令准备固定版本的依赖并启动应用。

```sh
cd controller
dart tool/prepare.dart
flutter pub get
flutter run
```

BaoCode 依赖来自 [baocode-dev/baocode](https://github.com/baocode-dev/baocode)，版本由 controller/tool/prepare.dart 锁定。适配补丁在 controller/tool/baocode.patch，生成的依赖目录 .build/bao 不提交。保留上游 [GPLv3 许可](LICENSE)。
