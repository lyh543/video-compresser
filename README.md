# 视频压缩 (VideoCompressor)

使用 Android MediaCodec 硬件编解码，把手机中的视频转码为 H.265 (HEVC) 的 MP4，并按目标码率控制体积。

## 功能

- 媒体库按修改日期浏览视频（转换/还原会保留原文件的修改时间），显示缩略图、时长、大小、码率；单击视频区域或缩略图左上角多选框进行多选，单击缩略图预览；可删除（移入回收站）或查看信息
- 转换前预检：展示源码率、目标码率、预计输出体积；源码率低于目标或已是 H.265 时默认不勾选
- 批量目标码率滑杆（Mbps）+ 单视频码率微调
- 后台转换队列：进度、速度、剩余时间、置顶、取消；前台服务 + 部分唤醒锁 + 常驻进度通知
- 状态页实时 CPU / GPU 曲线（最近 60 秒）；GPU 依赖系统开放读取权限，多数零售设备仅能显示 CPU
- SQLite 持久化：进程被杀后可恢复排队任务，中断任务自动重跑
- 转换完成后可选择覆盖原视频（原视频移入应用内回收站，压缩结果写回原路径）或保留原视频（压缩结果另存为「文件名_h265.mp4」）
- 回收站：列表删除的视频和转换前的原视频，缩略图网格、播放、多选还原（覆盖压缩视频 / 保留两者 / 取消）
- 设置：720p / 1080p / 4K 默认码率（按像素比例联动）、转换完成后保留原视频或覆盖原视频、所有文件访问、通知、电池优化、关于

## 构建

需要 Flutter 3.50.3、JDK 21、Android SDK 36。首次构建：

```bash
flutter pub get
dart run build_runner build
flutter build apk --release
```

APK 输出在 `build/app/outputs/flutter-apk/`。开发工具链使用本机环境：Flutter 由 FVM 管理（`~/.local/lib/fvm`），Android SDK 位于 `~/.local/lib/Android/Sdk`，JDK 21 使用系统安装。

测试视频使用 Git LFS 管理：

```bash
git lfs install
git clone git@github.com:lyh543/video-compresser.git
```

## 发布

推送 `v*` tag 会触发 GitHub Actions（[`.github/workflows/release.yml`](.github/workflows/release.yml)）：校验 tag 与 `pubspec.yaml` 版本一致，运行 `flutter analyze` / `flutter test`，构建 release APK 并创建 GitHub Release。

```bash
git tag -a v0.0.1 -m "v0.0.1"
git push origin v0.0.1
```

发布页：<https://github.com/lyh543/video-compresser/releases>

### 签名

Release APK 使用固定 keystore 签名。CI 从仓库 Secrets 还原签名材料并生成 `android/key.properties`，需要配置：

| Secret | 说明 |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | release keystore 的 Base64（单行） |
| `ANDROID_KEYSTORE_PASSWORD` | keystore 密码 |
| `ANDROID_KEY_ALIAS` | key alias |
| `ANDROID_KEY_PASSWORD` | key 密码 |

本地构建可自行创建 `android/key.properties` 并指向本地 keystore；文件缺失时回退到 debug 签名，仅用于开发调试。**keystore 和密码请另行备份，丢失后无法覆盖升级已安装的应用。**

## 测试

```bash
flutter test
```

- 单元测试：码率比例/格式、队列数据库、回收站还原、转换预检、FFmpeg 参数构建、CPU/GPU 曲线。
- 主流程 e2e（无 GPU）：`test/e2e/conversion_flow_test.dart` 用假编码器 + 临时目录驱动真实队列引擎，覆盖成功转换、进度、失败、零拷贝回退、取消、置顶、杀进程恢复、提交中断恢复、还原。
- UI e2e：`test/e2e/ui_conversion_flow_test.dart` 使用假的权限/媒体/队列引擎，覆盖 列表 → 多选 → 转换配置 → 入队 → 状态页。
- 硬件转码仍通过真机 `integration_test` 验证；测试不需要 GPU。

## 技术说明

- 转码只改变码率，**不改变分辨率**，以保证 FFmpeg 全程使用 MediaCodec surface，避免 CPU 缩放。
- 前台服务与唤醒锁由 `ConversionService` 持有；通知进度由 FFmpeg 的 statistics 回调驱动。
- 临时文件位于应用外部存储目录，与原视频同卷，提交时通过 rename 原子替换。
- 媒体移动/写回依赖「所有文件访问」(MANAGE_EXTERNAL_STORAGE)，适用于侧载分发。

## 图标

应用图标基于 Google Material Icons (`movie`、`file_download`) 组合修改，遵循 Apache License 2.0：

- https://github.com/google/material-design-icons

## 依赖

- flutter_riverpod, drift (SQLite), photo_manager, ffmpeg_kit_flutter_new_min (LGPL, MediaCodec), video_player, permission_handler
