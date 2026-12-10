# 第三方组件与许可证声明

本项目以 [GPL-3.0](LICENSE) 发布。下列组件随本项目分发或以源码形式包含在本仓库中，
各自的许可证以原文为准（完整文本见各组件包内的 `LICENSE` 文件或上游仓库）。

## 源码包含在本仓库中的组件

| 组件 | 位置 | 许可证 | 说明 |
|---|---|---|---|
| [Kazumi](https://github.com/Predidit/Kazumi) | 派生代码位于 `app/lib/player/` 等 | GPL-3.0 | 播放器的分层结构、弹幕控制层、界面版式参考自 Kazumi。本项目因包含其衍生作品，整体以 GPL-3.0 发布。 |
| [media_kit](https://github.com/media-kit/media-kit) | `app/third_party/media_kit` | MIT | 上游 fork（Predidit 版，带 native assets 构建 hook），本地改动见文件内 `[CYC 本地改动]` 注释。 |
| [media_kit_video](https://github.com/media-kit/media-kit) | `app/third_party/media_kit_video` | MIT | 同上。 |

## 二进制分发

| 组件 | 位置 | 许可证 | 说明 |
|---|---|---|---|
| libmpv（mpv） | `app/third_party/media_kit/prebuilt/default-arm64-v8a.jar` 内 | GPL-2.0-or-later | 由 [Predidit/libmpv-android-video-build](https://github.com/Predidit/libmpv-android-video-build) v1.3.1 预编译（含 libplacebo + Vulkan）。以动态链接方式调用，宿主程序可自行替换。 |
| Anime4K 着色器 | `app/assets/shaders/` | MIT | 上游 [bloc97/Anime4K](https://github.com/bloc97/Anime4K)。 |

## 运行期依赖（通过 pub 获取，未随仓库分发）

| 组件 | 许可证 |
|---|---|
| Flutter / Dart SDK | BSD-3-Clause |
| dio、provider、shared_preferences、flutter_cache_manager、path_provider、url_launcher | BSD-3-Clause（Flutter Authors 及各自作者） |
| dynamic_color | Apache-2.0 |
| canvas_danmaku | MIT（Predidit） |
| screen_brightness | MIT（Jack Liu） |
| flutter_volume_controller | MIT（yosemiteyss） |
| material_new_shapes | MIT（Agbama Gifted） |

## 内容与数据

本仓库不包含任何番剧数据、视频文件、字幕或弹幕内容；App 运行时的数据全部由
cycani.org 的接口在用户本地获取。仓库内的截图仅为界面展示用途。