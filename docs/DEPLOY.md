# 在 PC 上部署与调试

本项目使用本机环境中的工具链：

- Flutter 3.50.3：`~/.local/lib/fvm/versions/3.50.3`（FVM / `.fvm/flutter_sdk`）
- Android SDK：`~/.local/lib/Android/Sdk`
- JDK 21：`/usr/lib/jvm/java-21-openjdk`
- Pub / Gradle 缓存：`~/.pub-cache` / `~/.gradle`

## 1. 准备

```bash
cd /home/liu/git/github/video-compressor
adb devices                 # 应能看到设备（USB 或无线调试）
```

手机侧：

1. 开发者选项 → 打开「USB 调试」。
2. 打开「USB 安装」（小米/红米必须，否则 `INSTALL_FAILED_USER_RESTRICTED`）。
3. 首次连接时在手机上点「允许 USB 调试」。

## 2. 构建与安装

```bash
flutter pub get
dart run build_runner build        # 修改 Drift 表后执行
flutter build apk --debug          # 或 --release
adb install -r build/app/outputs/flutter-apk/app-debug.apk
adb shell am start -n com.videocompressor.video_compressor/.MainActivity
```

无线调试：

```bash
adb pair <ip>:<pair-port>          # Android 11+
adb connect <ip>:<port>
```

## 3. 查看日志

```bash
# 只看 Flutter 与崩溃
adb logcat -s flutter:V AndroidRuntime:E

# 转码/原生日志
adb logcat | grep -E "flutter|ffmpeg|FFmpeg|ConversionService|MediaCodec"

# 运行中持续跟踪（需要 debug 构建）
flutter attach -d <device-id>
flutter logs -d <device-id>
```

## 4. 验证前台服务与唤醒锁

```bash
adb shell dumpsys activity services com.videocompressor.video_compressor | grep -A5 ConversionService
adb shell dumpsys power | grep -A3 "VideoCompressor:conversion"
adb shell dumpsys notification --noredact | grep -A8 "conversion_progress"
```

## 5. 查看 SQLite 与回收站（debug 构建可用 run-as）

```bash
adb shell run-as com.videocompressor.video_compressor ls -l app_flutter
adb exec-out run-as com.videocompressor.video_compressor \
  cat app_flutter/video_compressor.sqlite > /tmp/vc.sqlite
# 如存在 -wal/-shm 一并拉取
sqlite3 /tmp/vc.sqlite 'select display_name,status,progress from conversion_tasks;'

adb shell ls -l /sdcard/Android/data/com.videocompressor.video_compressor/files/trash
```

## 6. 常见问题

- `INSTALL_FAILED_USER_RESTRICTED`：开发者选项里打开「USB 安装」，并在手机上确认安装。
- `input tap` 报 `INJECT_EVENTS`：MIUI 需打开「USB 调试（安全设置）」；或直接用集成测试 / 手动操作。
- 前台服务不显示：确认已授予通知权限、未在系统设置中限制后台。
- 转换失败：查看状态页「最近完成」里的 FFmpeg 错误；常见原因是该设备不支持 `hevc_mediacodec` 或输入编码特殊（HDR/10-bit）。

## 7. 测试

```bash
flutter test
flutter test integration_test/restore_flow_test.dart -d <device-id>
```
