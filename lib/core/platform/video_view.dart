import 'package:video_player/video_player.dart';

/// View type used by every in-app player.
///
/// The texture view is backed by an ImageReader on Android 10+, and the
/// ImageReader backend ignores the decoder's crop rectangle. Hardware HEVC
/// encoders pad the coded frame to a multiple of 16 (1920x1080 is coded as
/// 1920x1088), so the texture view renders that padding as a green/white strip
/// along one edge. A platform view uses a SurfaceView, where the crop is
/// applied by the platform, matching what other players show.
const VideoViewType kInAppVideoViewType = VideoViewType.platformView;
