# 测试与真机验收

## 自动化测试

主机侧测试（无需设备/GPU）：

```bash
flutter test
```

只跑主机侧 e2e（不依赖设备/GPU）：

```bash
flutter test test/e2e
```

- 引擎用 `EncoderGateway` 抽象，测试注入 `FakeEncoder`（`test/support/fake_encoder.dart`），真实 FFmpeg/MediaCodec 不参与；
- 队列用临时目录与内存 SQLite，不调用 path_provider；
- 主流程 e2e：`test/e2e/conversion_flow_test.dart`（当前 15 个用例，使用假编码器，含软件回退选择）；
- UI e2e：`test/e2e/ui_conversion_flow_test.dart`（假权限/媒体/队列引擎）；
- 上述 e2e 都在主机上运行，AVD/设备没有硬件 HEVC 编码器不影响它们；
- 设备端测试是 `integration_test/`，不会被 `flutter test` 自动运行，需要 `-d` 指定设备单独执行；`restore_flow_test.dart` 在真机验证，且依赖一次成功转换产生的回收站条目。

设备端真实编解码 e2e：

```bash
flutter test integration_test/codec_flow_test.dart -d emulator-5554
```

该测试自动生成一条普通 H.264 视频和一条带旋转元数据的 H.264 视频，通过真实 `QueueEngine` + FFmpegKit 连续转换，验证输出编码（硬件路径 HEVC、软件路径 H.264）、旋转元数据保持以及无硬件编码器时的 x264 软件回退；不需要预设媒体文件。软件转换会明显慢于真机硬件编码。

# 真机验收清单

前置：`adb devices` 能看到设备；已安装 debug APK。

```bash
adb install -r build/app/outputs/flutter-apk/app-debug.apk
adb shell am start -n com.videocompressor.video_compressor/.MainActivity
adb logcat -s flutter:V AndroidRuntime:E ConversionService:V
```

## 基础流程

1. 首启依次授予：视频访问、所有文件访问、通知、忽略电池优化。
2. 视频页显示缩略图/时长/大小，按日期分组；单击可播放。
3. 单击预览图左侧复选框或视频文字区域多选；单击缩略图预览；删除（移入回收站）、查看信息、全选、FAB 数字。
4. 转换 Sheet：源码率、目标码率、预计体积；低于目标的默认不勾选，可勾回；确认底部的「保留原视频」复选框默认值与设置一致，修改后立即持久化。
5. 开始转换：SnackBar + 状态页出现任务 + 常驻通知（百分比 + 速度倍率 + 剩余时间 + 队列数）。
6. 转换完成：原视频进入回收站，压缩结果在原路径；媒体库可播放。
7. 状态页：无硬件 HEVC 编解码器时常驻显示「正在使用软件编解码」warning；有硬件时不显示。
8. 转换设置里的「保留原视频」：勾选后再次打开应保持勾选；不勾选时覆盖原视频。

## 边界

- 4K30 H.264 → 4K H.265，码率 20 Mbps
- 竖屏（旋转元数据）视频
- HEVC 源视频
- HDR/10-bit 源（应默认跳过）
- 无音轨视频
- 4K60、长视频（>10 分钟）
- 取消正在转换 / 取消排队
- 转换中杀进程（`adb shell am force-stop`）后重启，任务应重新排队
- 转换中锁屏 10 分钟，进度应继续
- 置顶排队任务
- 回收站：播放、多选、覆盖还原、保留两者还原
- 存储不足、权限被撤销

## 已知需真机确认

- `-hwaccel mediacodec` 是否被该 FFmpeg 构建识别；否则自动走 `h264_mediacodec` / `hevc_mediacodec` 解码；无可用硬件编解码器时使用 x264 软件路径
- 真机硬件路径的旋转元数据方向（设备端 `codec_flow_test` 已覆盖软件回退路径）
- MediaCodec 编码器对 `-b:v` 的实际控制精度
- 硬件 HEVC 编码器是否生成真正的 IDR/CRA 关键帧；若只生成普通 I 帧，应用应自动回退硬件 H.264，拖动进度条时音视频都应正常
- 通知与前台服务在国产 ROM 后台策略下的存活情况
- 软件 x264 编码在无硬件编解码器设备上的速度、耗电和码率控制精度

## 2026-12-11 真机结果（Xiaomi Pad 5 / Android 13）

已通过：

- 1080p H.264 → H.265，CBR 目标 2 Mbps，实测视频轨 2.000 Mbps，总码率 2.002 Mbps
- 转换完成：原视频进入回收站，输出写回原路径，MediaStore 行大小同步更新
- 杀进程（`am force-stop`，进度 11%）后重启：任务自动重新排队并完成（attempt=1）
- 转换中前台服务通知显示「正在转换 21%」，进度条 21/100；持有 `VideoCompressor:conversion` 部分唤醒锁
- 取消：任务删除、临时目录清空、源文件不受影响
- 回收站「覆盖」还原：压缩文件删除、原视频恢复、MediaStore 大小恢复为原值
- 回收站「保留两者」还原：原视频恢复，压缩文件重命名为 `_h265`
- 列表码率回退：HEVC 源显示 2.02 Mbps（不再「未知」），并自动提示「已是 H.265 且码率不高于目标」
- 静默刷新：新增视频后切换 Tab 无需 loading 即出现；转换完成后列表自动更新大小/码率
- 平板回收站网格改为自适应列数（最大 360dp）

