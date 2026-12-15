# 测试与真机验收

## 自动化测试（无需 GPU/设备）

```bash
flutter test
```

- 引擎用 `EncoderGateway` 抽象，测试注入 `FakeEncoder`（`test/support/fake_encoder.dart`），真实 FFmpeg/MediaCodec 不参与；
- 队列用临时目录与内存 SQLite，不调用 path_provider；
- 主流程 e2e：`test/e2e/conversion_flow_test.dart`（9 个用例）；
- UI e2e：`test/e2e/ui_conversion_flow_test.dart`（假权限/媒体/队列引擎）；
- 设备 AI 编译器/GPU 路径通过 `integration_test/restore_flow_test.dart` 在真机验证。

# 真机验收清单

前置：`adb devices` 能看到设备；已安装 debug APK。

```bash
source .tooling/env.sh
adb install -r build/app/outputs/flutter-apk/app-debug.apk
adb shell am start -n com.videocompressor.video_compressor/.MainActivity
adb logcat -s flutter:V AndroidRuntime:E ConversionService:V
```

## 基础流程

1. 首启依次授予：视频访问、所有文件访问、通知、忽略电池优化。
2. 视频页显示缩略图/时长/大小，按日期分组；单击可播放。
3. 单击视频或缩略图左上角多选框多选；单击缩略图预览；删除、查看信息、全选、FAB 数字。
4. 转换 Sheet：源码率、目标码率、预计体积；低于目标的默认不勾选，可勾回。
5. 开始转换：SnackBar + 状态页出现任务 + 常驻通知（百分比 + 队列数）。
6. 转换完成：原视频进入回收站，压缩结果在原路径；媒体库可播放。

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

- `-hwaccel mediacodec` 是否被该 FFmpeg 构建识别；否则自动走 `h264_mediacodec` / `hevc_mediacodec` 解码
- 旋转元数据的输出方向
- MediaCodec 编码器对 `-b:v` 的实际控制精度
- 通知与前台服务在国产 ROM 后台策略下的存活情况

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


## 资源曲线限制

Android 12+ 在多数设备上对普通应用隐藏 `/proc/stat`，GPU sysfs 也通常被 SELinux 拒绝。实现策略：

- `/proc/stat` 可读时显示系统 CPU；否则回退到本应用进程 CPU，并在图表下标注「系统限制：CPU 仅统计本应用进程」。
- 尝试读取 Adreno/Mali 常见 GPU 节点；不可读时显示 `GPU N/A` 与说明，不会崩溃或阻塞。
- 图表仅在状态 Tab 可见且 App 前台时每秒采样；切换回来时会重置采样基线，避免跨空白期算出错误均值。
- 已用 widget test 覆盖采样、GPU 不可用与销毁计时器。
