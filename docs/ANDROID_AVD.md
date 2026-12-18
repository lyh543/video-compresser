# Android 虚拟机（AVD Manager）使用与测试指南

本文说明如何用 AVD Manager（Android Studio 的 Device Manager，也常被误写为 ADV Manager）创建、启动 Android 虚拟机，并在其中做手动测试和自动化测试。

本文最后更新于 2026-12-18。当前应用已支持「无硬件 HEVC 编解码器时使用软件 x264 编码」：AVD 不再只能卡在 0%，而是可以在软件模式下完成转换，但性能不能代表真机。

## 结论：AVD 没有硬件 HEVC 编码器，应用会回退到软件编码

### AVD 的 codec 情况

本次使用的 API 34、`google_apis`、x86_64 镜像中：

- 解码器 `c2.goldfish.h264.decoder`、`c2.goldfish.hevc.decoder` 标记为 `hw-accelerated: 1`。它们是**模拟器提供的虚拟解码器**，不是手机 SoC 的厂商 codec。
- 编码器没有厂商硬件实现。`dumpsys media.player` 中 HEVC 编码只有 `c2.android.hevc.encoder`（`software-only: 1`，声明尺寸范围最大 512×512）。该软件 MediaCodec 编码器不适合作为本项目主路径。
- 独立的 FFmpegKit 构建：当前依赖 `ffmpeg_kit_flutter_new_min_gpl`，启用了 MediaCodec 和 libx264（同时打包了仅支持 10 位的 libx265）。设备缺少硬件 HEVC 编解码器时，应用使用 FFmpeg 软件解码 + x264 编码。

### 应用的选择逻辑

应用通过 Android `MediaCodecList` 查询是否存在**同时具备**硬件 HEVC 编码器和硬件 HEVC 解码器：

- 两者都存在：走原来的 MediaCodec 硬件路径（优先零拷贝）。
- 任一不存在：走软件路径，不再尝试 MediaCodec 编码；FFmpeg 软件解码，x264 编码。
- 状态页会显示一条常驻的「正在使用软件编解码」warning，不会因为切换 Tab 或没有队列任务而消失。
- 软件路径速度明显慢于真机硬件编码，这是预期行为。

因此，回答“AVD 能否使用 ffmpeg 硬件加速”：

| 能力 | AVD（API 34，google_apis x86_64） | 真机 |
| --- | --- | --- |
| 硬件 HEVC 解码 | 有模拟器虚拟解码器 | 有厂商硬件解码器 |
| 硬件 HEVC 编码 | 无 | 有厂商硬件编码器 |
| 本项目的压缩转换 | 可完成，走软件 x264（H.264），速度慢 | 可验收硬件 H.265 编码 |
| 码率精度 / 速度 / 4K / HDR / 厂商 codec 兼容性 | 不可信 | 必须 |

结论：AVD 适合做 UI、权限、MediaStore、数据库、回收站、队列状态以及软件编解码流程的功能测试；**不能用它验收真机硬件转码性能、码率控制精度和厂商编码器兼容性**。AVD 的「MediaCodec 硬件解码器」也不代表应用在 AVD 上会使用硬件解码——只要硬件编码器缺失，应用就走完全软件路径。

> AVD Manager 里的「Graphics: Hardware/Software」只是 GPU 图形加速设置，不是视频编解码硬件加速开关。

### 许可证提示

`ffmpeg_kit_flutter_new_min_gpl` 含 GPL-3.0 的 x264/x265 组件。使用它的应用需按 GPL-3.0 兼容方式分发；如果项目不能接受 GPL，就需要改回不含 GPL 组件的构建，并放弃无硬件编码器时的软件转码。详见 [README.md](../README.md) 的依赖说明。

## 1. 环境与本机 AVD

本次验证环境：

| 项目 | 值 |
| --- | --- |
| Android SDK | `~/.local/lib/Android/Sdk` |
| JDK | `/usr/lib/jvm/java-21-openjdk` |
| Flutter | 3.50.3（FVM） |
| Emulator | 35.2.10.0 |
| AVD | `vc_api34` |
| 设备配置 | Pixel 5，1080×2340 |
| 系统镜像 | `system-images;android-34;google_apis;x86_64` |
| AVD 内存 / 数据分区 | 4 GB / 6 GB |
| 启动方式 | 无窗口，`-gpu swiftshader_indirect` |
| adb 序列号 | `emulator-5554` |

AVD 文件位于 `~/.android/avd/vc_api34.avd`。本机已经创建过该 AVD。若机器重启或模拟器退出，按第 2.4 节重新启动即可。

### 虚拟化检查

```bash
ls -l /dev/kvm
$HOME/.local/lib/Android/Sdk/emulator/emulator -accel-check
# 期望输出：KVM (version 12) is installed and usable.
```

如果当前用户没有 KVM 权限，把用户加入 `kvm` 组后重新登录；如果 `/dev/kvm` 不存在，需要在 BIOS 打开虚拟化，或检查宿主是否支持嵌套虚拟化。

## 2. 创建和启动 AVD

### 2.1 安装 SDK 组件

```bash
export JAVA_HOME=/usr/lib/jvm/java-21-openjdk
export ANDROID_SDK_ROOT=$HOME/.local/lib/Android/Sdk
export PATH=$ANDROID_SDK_ROOT/cmdline-tools/latest/bin:$ANDROID_SDK_ROOT/platform-tools:$ANDROID_SDK_ROOT/emulator:$JAVA_HOME/bin:$PATH

sdkmanager "platform-tools" "emulator" "system-images;android-34;google_apis;x86_64"
yes | sdkmanager --licenses
```

`platform-tools` 提供 `adb`，`emulator` 提供模拟器，最后一个包是系统镜像。安装后的镜像约占 4.2 GB。

### 2.2 用 AVD Manager 图形界面创建

1. 打开 Android Studio，进入 **Tools → Device Manager**（AVD Manager）。
2. 点击 **Create Virtual Device**，选择 **Phone → Pixel 5**。
3. 选择 **Android 14.0（API 34）→ Google APIs**，架构选 **x86_64**，然后下载镜像。
4. 在 **Advanced Settings** 中：
   - RAM 设为 4096 MB；
   - Internal Storage 设为 6144 MB（默认 800 MB 放不下测试视频）；
   - Graphics 选 **Software**（无桌面服务器推荐），有可用桌面 GPU 时可选 Hardware；
   - Keyboard 选启用。
5. 完成创建后，在 Device Manager 中启动 AVD。

命令行方式与图形界面等价。

### 2.3 用命令行创建

```bash
echo no | avdmanager create avd \
  -n vc_api34 \
  -k "system-images;android-34;google_apis;x86_64" \
  -d pixel_5
```

然后编辑 `~/.android/avd/vc_api34.avd/config.ini`，至少确认以下字段：

```ini
disk.dataPartition.size=6G
hw.ramSize=4096M
hw.gpu.enabled=yes
hw.gpu.mode=swiftshader_indirect
hw.keyboard=yes
showDeviceFrame=no
```

`avdmanager list avd` 可以查看已有 AVD。

### 2.4 启动与停止

无桌面环境启动（本次使用的方式）：

```bash
$ANDROID_SDK_ROOT/emulator/emulator -avd vc_api34 \
  -no-window -no-audio -no-boot-anim -no-snapshot \
  -gpu swiftshader_indirect -memory 4096 -cores 4
```

有桌面环境时去掉 `-no-window`，即可看到模拟器窗口。日常快速启动也可以去掉 `-no-snapshot` 使用快照；做可重复测试时建议冷启动。

后台启动并记录日志：

```bash
nohup $ANDROID_SDK_ROOT/emulator/emulator -avd vc_api34 \
  -no-window -no-audio -no-boot-anim -no-snapshot \
  -gpu swiftshader_indirect -memory 4096 -cores 4 \
  > /tmp/vc-avd.log 2>&1 &
```

等待开机完成：

```bash
adb devices -l
adb -s emulator-5554 wait-for-device
until [ "$(adb -s emulator-5554 shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ]; do
  sleep 2
done
adb -s emulator-5554 shell getprop ro.build.version.release   # 14
adb -s emulator-5554 shell wm size                            # Physical size: 1080x2340
```

停止：

```bash
adb -s emulator-5554 emu kill
```

也可以在 Device Manager 中停止。

> 如果启动多个 AVD，使用 `-port 5556` 等参数指定端口，并通过 `adb -s emulator-5554`、`-s emulator-5556` 区分。

### 2.5 手动操作界面

- 在有桌面的机器上，直接使用 Android Studio 启动 AVD，在模拟器窗口中操作。
- 无窗口启动时，推荐使用 [scrcpy](https://github.com/Genymobile/scrcpy) 镜像：

  ```bash
  scrcpy -s emulator-5554
  ```

  如果模拟器在远端服务器：

  ```bash
  # 在本地工作站执行，把远端 5555 转发到本地
  ssh -N -L 5555:127.0.0.1:5555 user@server

  # 另一个终端
  adb connect 127.0.0.1:5555
  scrcpy -s 127.0.0.1:5555
  ```

- 只用命令行也可以手动检查：用 `adb exec-out screencap -p > screen.png` 截图，用 `adb shell input tap X Y` 点击，用 `adb shell input keyevent` 按键。

## 3. 安装应用和准备测试数据

```bash
cd /home/liu/git/github/video-compressor
export PATH=$PWD/.fvm/flutter_sdk/bin:$PATH
export JAVA_HOME=/usr/lib/jvm/java-21-openjdk
export ANDROID_SDK_ROOT=$HOME/.local/lib/Android/Sdk
export PATH=$JAVA_HOME/bin:$PATH

flutter pub get
flutter build apk --debug
adb -s emulator-5554 install -r build/app/outputs/flutter-apk/app-debug.apk
```

也可以直接使用已有的 debug APK。`x86_64` 镜像需要 APK 包含 `lib/x86_64/`；本项目的 debug APK 带有 `arm64-v8a`、`armeabi-v7a`、`x86_64` 三套 ABI。

应用包名是 `com.videocompressor.video_compressor`。首次启动应用会请求权限，也可以提前用 adb 授予（API 34）：

```bash
P=com.videocompressor.video_compressor

adb -s emulator-5554 shell pm grant $P android.permission.READ_MEDIA_VIDEO
adb -s emulator-5554 shell pm grant $P android.permission.POST_NOTIFICATIONS
adb -s emulator-5554 shell appops set $P MANAGE_EXTERNAL_STORAGE allow
adb -s emulator-5554 shell dumpsys deviceidle whitelist +$P
```

`MANAGE_EXTERNAL_STORAGE` 是特殊权限，用 `appops` 授予。关闭动画可以减少自动化测试中的时序问题：

```bash
adb -s emulator-5554 shell settings put global window_animation_scale 0
adb -s emulator-5554 shell settings put global transition_animation_scale 0
adb -s emulator-5554 shell settings put global animator_duration_scale 0
```

放入测试视频并让 MediaStore 扫描：

```bash
adb -s emulator-5554 push testmedia/sample_720p_noaudio.mp4 /sdcard/Movies/
adb -s emulator-5554 push testmedia/sample_1080p.mp4 /sdcard/Movies/
adb -s emulator-5554 shell content call \
  --uri content://media --method scan_volume --arg external_primary
```

启动应用：

```bash
adb -s emulator-5554 shell am start \
  -n com.videocompressor.video_compressor/.MainActivity
```

软件 x264 编码比真机硬件编码慢，AVD 手动测试建议使用短小的测试视频。实际转换路径由设备的硬件 codec 情况自动决定，不需要手动切换。

## 4. 手动测试

### 4.1 基础流程

1. 启动应用，确认视频列表显示缩略图、时长、大小、码率。
2. 单击预览图左侧的复选框或视频文字区域多选，确认底部导航栏和「转换」按钮状态正确。
3. 单击「转换」打开转换设置。确认：
   - 源码率、目标码率、预计输出体积正常；
   - 弹窗底部的「保留原视频」复选框默认值来自设置，修改后会持久化；
   - 未勾选时覆盖原视频并移入回收站；勾选时输出另存为「文件名_h265.mp4」。
4. 进入状态页，确认缺少硬件 HEVC 编解码器时显示「正在使用软件编解码」常驻 warning；有完整硬件 codec 时不显示。状态页不再提供 CPU/GPU 使用率统计。
5. 完成一次转换。AVD 会使用软件 x264，速度比真机慢；转换完成后检查媒体库中的大小和码率变化。
6. 把视频删除到回收站，确认文件从媒体库消失、回收站出现该视频；在回收站选中后还原。
7. 对带旋转元数据的视频重复一次转换，确认输出文件显示方向与源文件一致（旋转元数据保留）。

旋转测试视频可以在宿主机生成：

```bash
ffmpeg -display_rotation 90 -i testmedia/sample_720p_noaudio.mp4 \
  -c copy /tmp/sample_rot90.mp4
adb -s emulator-5554 push /tmp/sample_rot90.mp4 /sdcard/Movies/
adb -s emulator-5554 shell content call \
  --uri content://media --method scan_volume --arg external_primary
```

编码器会用 `-noautorotate` 保持帧数据方向，再在编码后用无损 stream-copy 回写显示矩阵。转换完成后可以把输出拉回宿主机用 `ffprobe` 检查 `rotation` 侧数据。

如果转换卡住，先看状态页是否已经显示软件模式 warning，检查 logcat 中是否有 FFmpeg/MediaCodec 错误；必要时清理：

```bash
adb -s emulator-5554 shell am force-stop com.videocompressor.video_compressor
adb -s emulator-5554 shell pm clear com.videocompressor.video_compressor
# pm clear 会清掉权限，需要按第 3 节重新授权
```

### 4.2 定位界面元素

应用是 Flutter 应用，可以用 uiautomator 获取语义节点和坐标：

```bash
adb -s emulator-5554 shell uiautomator dump /sdcard/window.xml
adb -s emulator-5554 exec-out cat /sdcard/window.xml > /tmp/window.xml
```

复选框移到了预览图左侧，且与预览图的可触控区域不重叠。可以用 dump 验证：

```text
选择视频   [44,455][176,587]
预览图     [209,428][495,615]
```

据此可以写 adb 手动操作脚本，例如点击第一个视频的复选框、打开转换、开始转换。坐标会随视频数量、屏幕密度和滚动位置变化，使用前先用 `uiautomator dump` 确认。

截图：

```bash
adb -s emulator-5554 exec-out screencap -p > /tmp/screen.png
```

### 4.3 查看日志、codec 和软件模式

```bash
# Flutter、FFmpeg、MediaCodec 相关日志
adb -s emulator-5554 logcat | grep -E "flutter|ffmpeg|FFmpeg|ConversionService|MediaCodec|CCodec|C2Soft"

# 应用进程内的状态
adb -s emulator-5554 shell dumpsys activity services com.videocompressor.video_compressor | grep -A5 ConversionService
adb -s emulator-5554 shell dumpsys power | grep -A3 "VideoCompressor:conversion"
```

查看当前设备实际暴露的 codec：

```bash
adb -s emulator-5554 shell dumpsys media.player > /tmp/mediaplayer.txt
grep -n -E "Media type 'video/(avc|hevc)'|Encoder |Decoder |software-only|hw-accelerated|size-range" /tmp/mediaplayer.txt
```

关键字段：

- `software-only: 1` / `hw-accelerated: 0`：软件实现；
- `software-only: 0` / `hw-accelerated: 1`：设备标记为硬件加速；
- `size-range`：该 codec 支持的分辨率范围。

本次 API 34 x86_64 镜像是 `c2.goldfish.*` 虚拟解码器 + 没有厂商硬件 HEVC 编码器。应用不依赖 AVD 的 `c2.android.hevc.encoder`，而是在硬件编码器不可用时使用 x264。

### 4.4 手动验收范围

AVD 上建议覆盖：

- 视频列表、缩略图、排序、日期分组、刷新；
- 预览图左侧复选框、多选、右侧文字区域单击选择；
- 转换设置弹窗的「保留原视频」复选框、目标码率、预计体积；
- 无硬件 codec 时状态页的常驻软件编码 warning；
- 软件 x264 转换、取消、删除/恢复；
- 带旋转元数据视频的方向保持。

需要真机覆盖：

- 硬件 H.265 编码、码率精度、速度；
- 4K、HDR/10-bit、长视频、4K60；
- 前台服务、唤醒锁和通知在国产 ROM 后台策略下的存活；
- 厂商 codec 兼容性和硬件编码失败时的边界。

## 5. 自动化测试

### 5.1 主机侧测试（不依赖 AVD）

`test/e2e/` 下的 e2e 使用 `FakeEncoder`、假权限/媒体/队列引擎和内存数据库，不加载真实 FFmpeg/MediaCodec。因此 AVD 没有硬件 HEVC 编码器不会影响这些 e2e。

```bash
# 全部主机测试（包含 e2e）
flutter test

# 只跑 e2e（15 个主流程用例 + 1 个 UI 用例）
flutter test test/e2e
```

本次运行结果：

- `flutter test`：**58 个测试通过**
- `flutter test test/e2e`：**16 个 e2e 用例通过**
- `flutter analyze`：无问题

它覆盖码率、队列、回收站、FFmpeg 参数、软件回退选择、旋转参数和 UI e2e。

### 5.2 设备端真实编解码 e2e

`integration_test/codec_flow_test.dart` 会自行生成带头部旋转元数据的 H.264 测试视频，使用真实的 `QueueEngine` + FFmpegKit 连续转换两条任务，验证：

- 真实 FFmpeg 解码/编码流程能执行；
- 缺少硬件 HEVC 编解码器时走 x264 软件回退；
- 连续两次转换不崩溃；
- 输出编码与路径一致（硬件 HEVC / 软件 H.264），旋转元数据与源视频一致。

运行：

```bash
flutter test integration_test/codec_flow_test.dart -d emulator-5554
```

这个测试不需要预先推媒体文件，也不依赖 MediaStore；在 AVD 上已经通过。它验证的是软件路径的功能正确性，不代表真机硬件编码性能。

### 5.3 设备端回收站测试

现有用例 [integration_test/restore_flow_test.dart](../integration_test/restore_flow_test.dart) 在设备上执行「回收站 → 还原 → 覆盖压缩后的视频」流程。

**前置条件：** 回收站中要有一个带压缩版本的条目，即一次成功转换后原视频被移入回收站的条目（`converted_path` 非空）。从媒体库直接删除的视频没有压缩版本，还原时会跳过「覆盖压缩后的视频」对话框。

现在 AVD 可以通过软件转换生成这个 fixture：

1. 按第 3 节安装应用并准备视频；
2. 在应用里用软件 x264 完成一次转换；
3. 运行：

```bash
flutter test integration_test/restore_flow_test.dart \
  -d emulator-5554 --no-uninstall
```

本次在 AVD 上先用软件转换生成了带压缩版本的回收站 fixture，然后通过该用例。集成测试运行前需要媒体/通知权限已授予，否则系统权限对话框会挡住自动化操作。

### 5.4 测试 APK 的行为

- `flutter test integration_test/...` 会用测试入口覆盖 `build/app/outputs/flutter-apk/app-debug.apk`。之后如果直接安装并启动这个 APK，看到的是空白/闪屏而不是正常界面；做手动测试前要重新执行 `flutter build apk --debug`。
- 集成测试默认在结束时卸载应用，清掉应用数据和权限。需要保留时加 `--no-uninstall`；但保留的是 integration test 构建的 APK，手动测试前仍要重新构建并安装正常 debug APK。
- 设备端真实编解码测试不依赖 `test/e2e` 的 FakeEncoder；两者都保留：主机 e2e 快速验证队列逻辑，设备 e2e 验证真实 codec 流程。

### 5.5 后续在 AVD 上写测试

适合 AVD 的设备端测试：

- 应用冷启动、权限、设置页、媒体库列表；
- 从媒体库删除到回收站、无压缩版本的还原；
- 前台服务/通知、数据库持久化、旋转元数据；
- 软件 x264 转换（速度慢，使用短视频）；
- `dumpsys media.player` 类设备能力断言。

需要避免的依赖：

- 不要假设 AVD 拥有硬件 HEVC 编码器，也不要用 4K/HDR 做 AVD 性能验收；
- 不要依赖厂商 codec 名称；
- 真实硬件性能、码率精度和厂商兼容性放到真机/设备农场。

### 5.6 CI

CI 可以继续在宿主上运行 `flutter test`（本项目发布 workflow 已这样做）。若在 CI 中跑 AVD：

- runner 必须提供 KVM；
- 可以先安装 normal debug APK 并授予权限，再运行 integration test；
- 只把不依赖真机硬件编码的用例放进 AVD job；
- `codec_flow_test.dart` 可在 AVD 上用软件路径执行，但它不能替代真机硬件验收。

## 6. 本次验证记录

时间：2026-12-18（Asia/Shanghai）。

环境：Linux x86_64 + KVM；Android Emulator 35.2.10；AVD `vc_api34`；API 34；`system-images;android-34;google_apis;x86_64`；Pixel 5；4 GB RAM；6 GB 数据分区；`-no-window -gpu swiftshader_indirect`。

结果：

1. AVD 正常启动，`adb devices` 可见 `emulator-5554`，`sys.boot_completed=1`。
2. 状态页确认显示常驻的「正在使用软件编解码」warning；设备没有可用的硬件 HEVC 编码器。
3. 手动 UI 转换了一个 160×96 的 H.264 测试视频：在软件 x264 路径下完成，输出文件为 H.264；状态页同时显示 software warning。
4. `flutter test integration_test/codec_flow_test.dart -d emulator-5554`：两项真实 codec 转换（普通视频和旋转视频）通过，输出 HEVC，旋转元数据保持。
5. `flutter test integration_test/restore_flow_test.dart -d emulator-5554 --no-uninstall`：在 AVD 软件转换生成的回收站 fixture 上通过还原测试。
6. `flutter test`：58 个测试通过；`flutter test test/e2e`：16 个通过；`flutter analyze` 无问题。
7. 真机硬件编码路径、码率精度和性能仍按真机验收流程执行；AVD 没有硬件 HEVC 编码器这一点没有改变。

## 7. 故障排查

- **`/dev/kvm is not found` 或 `x86_64 emulation currently requires hardware acceleration`**：宿主机未开启 KVM/虚拟化。确认 BIOS 虚拟化、`kvm` 模块、`/dev/kvm` 权限；在容器中运行时需要 `--device /dev/kvm`；WSL2 需要启用嵌套虚拟化和 `nestedVirtualization`。
- **启动时报图形/OpenGL 错误**：改用 `-gpu swiftshader_indirect` 或 `-gpu software`；有桌面 GPU 时可以尝试 `-gpu host`。
- **`INSTALL_FAILED_INSUFFICIENT_STORAGE`**：AVD 默认数据分区只有 800 MB。把 `disk.dataPartition.size` 调到 `6G`，或通过 Device Manager 的存储设置调整。
- **`INSTALL_FAILED_NO_MATCHING_ABIS`**：系统镜像和 APK 的 ABI 不一致。使用 x86_64 镜像并确认 APK 包含 x86_64 库。
- **安装成功但启动白屏/只有闪屏**：可能安装的是 integration test 构建覆盖后的 APK；重新执行 `flutter build apk --debug` 再安装。
- **权限对话框导致自动化测试卡住**：测试进程无法点击系统权限对话框。提前安装 normal debug APK 并用 `pm grant`/`appops` 授权，再运行集成测试。
- **转换很慢**：AVD 没有硬件 HEVC 编码器，软件 x264 使用 CPU，速度慢是预期行为；状态页的常驻 warning 会提示。硬件性能验收要换真机。
- **状态页没有软件编码 warning，但转换很慢或失败**：检查 `videoCodecSupport` 的 native 探测结果和 logcat；确认当前 AVD 的 MediaCodecList 中没有误报的硬件 HEVC 编码器。
- **设备离线**：`adb devices` 无设备或 offline 时，先确认 emulator 进程和日志，再执行 `adb kill-server`、`adb start-server`；必要时冷启动（`-no-snapshot`）。
- **`pm clear` 之后权限丢失**：重新执行第 3 节的 `pm grant` 和 `appops` 命令。

## 参考

- [Android Emulator 硬件加速](https://developer.android.com/studio/run/emulator-acceleration)
- [管理 AVD（AVD Manager）](https://developer.android.com/studio/run/managing-avds)
- [Emulator 命令行参数](https://developer.android.com/studio/run/emulator-commandline)
- [FFmpeg MediaCodec 编码器在模拟器上的已知问题（ticket #10097）](https://trac.ffmpeg.org/ticket/10097)
- [ffmpeg_kit_flutter_new_min_gpl（含 GPL 组件的说明）](https://pub.dev/packages/ffmpeg_kit_flutter_new_min_gpl)
- [该项目测试与真机验收说明](../TESTING.md)
- [该项目 PC 部署与调试说明](DEPLOY.md)
