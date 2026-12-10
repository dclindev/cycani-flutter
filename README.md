# 次元城动画 · 第三方 Android 客户端（Flutter 实现）

仿 [Kazumi](https://github.com/Predidit/Kazumi) 的 UI 思路，对接 [cycani.org](https://www.cycani.org/) 的公开 Web 接口。

已在本机跑通：`flutter analyze` 0 error、release APK 构建成功、真实接口联调通过、UI 用真实数据渲染截图见下。

| 推荐 | 时间表 | 番剧目录 | 详情 | 我的 |
|---|---|---|---|---|
| ![](app/docs/screenshots/home.png) | ![](app/docs/screenshots/timetable.png) | ![](app/docs/screenshots/category.png) | ![](app/docs/screenshots/detail.png) | ![](app/docs/screenshots/mine.png) |

（推荐页轮播第二帧：`app/docs/screenshots/home-carousel-2.png`）

> 截图是同一套 Dart 代码的 Web 构建（便于无真机时目测布局），数据来自线上接口；Android 版 UI 完全一致。

- 许可证：[GPL-3.0](LICENSE)。本项目移植了 [Kazumi](https://github.com/Predidit/Kazumi) 的播放器与弹幕控制层，Kazumi 为 GPL-3.0，故本项目同样以 GPL-3.0 发布。
- 第三方组件与许可证清单：[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
- 仓库只包含客户端源码：不含站点数据、视频文件、接口凭据与签名密钥。

## 快速构建

```bash
cd app
flutter pub get
flutter build apk --release --target-platform android-arm64
# 产物：app/build/app/outputs/flutter-apk/app-release.apk
```

- 环境：Flutter 3.47.9 / Dart 3.13.7、JDK 17、Android SDK 36（minSdk 24 / targetSdk 36）
- 首次构建会经 `third_party/media_kit` 的 native assets hook 从随包预置的 jar 解出 `libmpv.so` 与
  `libmediakitandroidhelper.so`，不需要联网下载 libmpv
- release 签名读 `app/android/key.properties`（不入库，格式见下文「构建」一节）；文件缺失时自动退回 debug 签名，构建不会失败
- `flutter test` 跑全量用例；`test/player/` 是播放器部分

## 开发记录

以下按时间顺序记录迭代过程与真机反馈，保留原始结论和踩坑，便于后续维护时对照。

## 0. 迭代记录：真机反馈的三处问题

**① 从搜索返回推荐页会重复加载**
三层修复：`CatalogCache`（5 分钟 TTL + 同 key 并发单飞）+ 页面 `AutomaticKeepAliveClientMixin` + Shell 懒加载 tab（未访问过的 tab 不构建、不发请求）。
验证方式是统计真实网络请求（Playwright 拦截 `/api/*`）：

```
首屏：      index/recommend ×1
搜索后：    index/recommend ×1, videos/search ×1
返回推荐：  index/recommend ×1   ← 不再重复
切到时间表：index/weekday ×1
```

顺带修掉一个会致命的真 bug：`whenComplete(() => _inflight.remove(key))` 的回调把 Future 自身当返回值，
`whenComplete` 会等它完成 → 自等待死锁，首页会永远转圈。已改成语句块丢弃返回值，并补了单测。
`flutter test` 现在 97 个用例全绿（当时补的缓存单飞 / TTL / 模型映射 / 字段缺省 / 分集兜底 / 弹幕解析都还在，另加了接口契约测试）。

**② 首页顶部改轮播（按你给的参考图）**
满宽单卡 + 标题压在图片底部居中 + 页点指示器**叠在卡片内部底部居中**（白色实心/半透明）+ 5 秒自动播放，
手指拖动时暂停自动播。旧的「两侧叠压 0.88 viewportFraction」方案已废弃。副标题显示 `2026 · 日本 · 更新至 11 话`。

**③ 时间表按 Kazumi 版式重排**
- 标题旁显示季度（`2026年秋季`，按当前月份推导）
- 顶部两个胶囊：`全部类型 / TV动画 / 剧场版`、`热度优先 / 评分优先 / 集数优先`（都是真筛选，不是摆设）
- 横向日期条：周X + 日期数字，今天用实心药丸高亮，首次进入自动滚动到今天居中
- 列表从 3 列海报网格换成 Kazumi 那种横排卡片：左封面（84×112 圆角）+ 右侧标题 / `12 话 · 喜剧 · 校园` / 评分胶囊 / 更新信息

**④ 封面图空白（真机上看起来像“返回又在重载”）**
真机上列表封面全是灰块、只有首张轮播图能出来。原因是 `Image.network` 默认不带 Referer/UA，站点图片走的百度图床代理
对裸 UA 的请求会挂住/被限流。给所有封面请求加上站点 Referer + 浏览器 UA 后，实测封面全部正常加载
（`lib/widgets/common.dart` 里的 `kImageHeaders`，同时在 `errorBuilder` 里打了 `[img] fail ...` 日志便于排查）。

**⑤ 打包规格（按你的要求固定下来）**
- **只出 arm64**：`abiFilters` 里只留 `arm64-v8a`，插件自带的 armeabi-v7a / x86_64 `.so` 一并裁掉（APK 从 24.2MB → 23.9MB，且不再有多余 ABI）
- **release 使用正式签名**：`android/key.properties`（本地文件，不入库）指向本机的 keystore，别名用自定义值；
  `apksigner verify` 已核对，签名证书 SHA-256 = `d6b239a6b0a581dda7ec33e332736a532e6c0d8467afc289c27748fc3c8ba90e`

**⑥ 切分区/筛选不再“整页重载”**
原来切 `TV番组 ↔ 剧场番组`、切分类/年份/排序都是「清空列表 → 整页骨架 → 重新请求」，视觉上就是重载。现在：
- 保留旧列表，顶部只走 2px 线性进度条（`_switching`），不闪骨架
- 每个「分区+分类+年份+排序」组合都进 `CatalogCache`，切回去瞬时命中、不发请求
- 只有首次进入（列表为空）才显示整页骨架
实测（真机 25113PN0EC）：点「剧场番组」的 t=0 帧仍是旧 TV 列表 + 顶部细进度条，约 2s 后换成剧场版；
再点回「TV番组」时 t=0 帧就已经是新列表（缓存命中，无进度条）。

**⑦ 封面加磁盘缓存（返回时不再变灰）**
`Image.network` 依赖的 `ImageCache` 只在内存（约 100MB），浏览久了被淘汰，返回列表时封面又要重新走网络 → 看起来像“页面重载”。
现在改用 `flutter_cache_manager` 落盘 + 自定义 `CoverImageProvider`（`lib/data/cover_provider.dart`）：
同一张封面只会下载一次，之后从磁盘解码，杀掉进程再进也还在。实测返回列表时封面立刻可见。

**⑧ 顶栏修版式 + 加历史入口**
- 之前 `SliverAppBar` 背景透明（主题里 AppBar 默认透明），首页滚动时标题会压在轮播图上，看起来“不对劲” → 首页顶栏改为不透明底 + 去掉 scrolledUnder 阴影
- 去掉标题左侧那个地球图标（Kazumi 那边也没有），标题 `次元城` 改用主色
- 右侧新增「观看历史」入口（`Icons.history_rounded`），指向新页面 `pages/history_page.dart`：
  未登录显示登录引导，已登录列出 `/user/histories` 的记录（封面 / 集标题 / 进度条），数据 1 分钟缓存
- 历史条目组件抽到 `widgets/history_tile.dart`，「我的」页复用同一份

**⑨ 「我的」与设置页按 Kazumi 重做**
对照 Kazumi 的「我的」页重排版式：
- 顶部大标题 `我的` + 右上「设置」胶囊按钮（原来是右上角一个齿轮图标）
- **观看足迹**大卡：`看过番剧 / 观看集数` 两列大数字（由 `/user/histories` 去重统计），未登录显示 0 + “登录后开始累计”，点击进历史
- 两张快捷卡：`历史记录` / `我的追番`（后者是新页面 `pages/favorites_page.dart`，走 `/user/favorites`）
- 分组 **内容与偏好**：`外观设置`、`播放设置`（两者都是独立页）
- 分组 **数据与应用**：`缓存与清理`、`关于`（关于是独立页 `pages/about_page.dart`，仿 Kazumi：大标题/版本/项目与开源链接）

设置页（全部可持久化，`SharedPreferences`）：
- **外观设置是独立的一页** `pages/appearance_settings_page.dart`（版式对齐 Kazumi）：深色模式（跟随系统 / 浅色 / 深色）、
  配色方案（4 套种子色）、动态配色（Material You，跟随系统强调色，安卓 12+；不支持时开关置灰）、OLED 优化（深色纯黑背景）
- **播放设置也是独立页** `pages/playback_settings_page.dart`：默认倍速（0.75/1/1.25/1.5/2）、自动连播开关、默认开启弹幕；
  总设置页 `settings_page.dart` 只保留「外观设置 / 播放设置」两个入口和「数据与应用」，各行不再带副标题说明
- 数据与应用：清理封面缓存（`flutter_cache_manager`）、清理接口缓存（`CatalogCache`）、版本与致谢
- 动态取色用 `dynamic_color`：只借它取一个系统强调色（`getAccentColor`），再交给 Flutter 的 `ColorScheme.fromSeed`，
  避开它返回的 `material_ui` `ColorScheme` 与本工程 `ColorScheme` 的类型冲突；关掉「动态配色」就回落到种子色

这些设置会真正生效：播放页启动时读 `AppSettings` 决定初始倍速、是否自动连播、弹幕是否默认显示。

**⑩ 播放器整体重写（2026-12-06，照 Kazumi 的分层重做，旧实现废弃）**
旧播放器（`widgets/player_hud.dart`、`glow_seek_bar.dart`、`speed_menu.dart`、`player_gesture_layer.dart`、`danmaku_overlay.dart`）废弃，
逻辑一行测试都没有。新代码全部在 `lib/player/`，按 Kazumi 的分层组织；状态管理用 ChangeNotifier，不引入 mobx / flutter_modular：

| 层 | 文件 | 职责 |
|---|---|---|
| 内核 | `playback_engine.dart` | `PlaybackEngine` 抽象 + `MediaKitEngine`（media_kit / libmpv）；测试里换成假内核 |
| 状态 | `playback_controller.dart`、`seek_controller.dart`、`panel_controller.dart`、`danmaku_controller.dart`、`player_controller.dart` | 播放状态、交互式 seek、界面状态、弹幕投放；`player_controller` 把它们组合起来 |
| 页面逻辑 | `video_page_controller.dart`、`progress_recorder.dart` | 分集 / 线路 / 取播放地址 / 追番 / 发弹幕；续播判定与进度落盘、上报 |
| 舞台 | `player_item.dart`、`player_item_surface.dart`、`player_gesture_detector.dart`、`player_item_panel.dart`、`player_transport_bar.dart` | 画面 + 弹幕 + 点击层 + 面板 + 手势层叠在一起，只管交互 |
| 页面 | `pages/player_page.dart`、`episode_selection_panel.dart` | 竖屏 16:9 视频 + 下方选集；横屏 / 全屏占满 |

和旧实现比，行为上的变化：

- **切集 / 换线路「最后一次才算数」**：连点几集只有最后点的会播，晚到的播放地址直接作废；换集时上一集立刻停，不会一边转圈一边还在响。
- **进页提速**：拉分集和取播放地址**同时发**（猜着先取，猜错再按分集列表重取一次）；续播点直接用详情页带过来的
  服务端记录，**不再单独拉 `/user/histories`**。真机上接口这一段从约 1 秒降到 0.3 秒左右。
- **超分辨率（Anime4K）**：和 Kazumi 同一套原理——把 Anime4K 的 GLSL 交给 mpv 的 `glsl-shaders`
  （着色器打包在 `assets/shaders/`，启动时复制到应用目录）。播放页「更多」菜单可切关闭 / 效率档 / 质量档
  （质量档首次切换会弹性能提示），设置里也能选；默认关闭。
- **GPU Next 试过但回退了**：官方 `media_kit_libs_android_video` 的 libmpv 编译时 `libplacebo/vulkan` 都是 disabled，没有 `gpu-next`。
  试过把 Kazumi 用的 `Predidit/libmpv-android-video-build v1.3.1`（带 libplacebo + Vulkan）放进 `jniLibs` 替换，
  但在真机上 App 启动即黑屏（`MediaKit.ensureInitialized()` 加载这份 libmpv 失败，runApp 之前就中断），已回退到官方 libmpv。
  要再做需要连 adb 抓 `dlopen` 日志确认原因，或者整套换 Kazumi 的 media_kit + media_kit_video fork。

- **跳转反馈**：拖完进度条松手 / 点进度条跳转时，画面正中立刻出现小转圈（至少停留 320ms，不会闪），
  等内核把目标位置的画面解出来就收；状态由 `PlayerPlaybackController.seeking` 维护
  （内核报 seek 后首帧上屏、位置到目标、或 5 秒超时，三者任一收掉）。
  不用 mpv 的 `buffering` 判断——跳转前会先暂停，暂停下的 seek 往往不报 buffering。
- **出画面前垫封面**：取地址、内核找分片解码这几秒里，视频区显示「模糊封面背景 + 居中封面 + 转圈」而不是黑屏，
  画面真出来才淡出。判断「画面出来了」用 mpv 的 `seeking` 变 no（seek 后第一帧上屏），不是「解出第一帧」——
  续播时内核会先解到分片开头，离真正出画还差几秒。
- **续播判定**：本机记录和服务端历史都带时间戳，取新的那个；先按分集 id 对位，再按序号，都不行才用详情页给的续播点。
  看完的那集从下一集开头播，进度不足 5 秒的从这集开头播，不会拿 A 集的位置去播 B 集。
- **进度记录**：每秒更新，落盘 5 秒一次、上报 15 秒一次；暂停、拖动、切集、退出时立刻 flush。
  每次落盘 / 上报用的是当时的快照，上一集的位置不会记到新的一集头上。
- **打开失败**：mpv 的错误日志翻译成看得懂的原因（格式不认识、域名解析失败、被拒绝、连接失败），另有 20 秒超时兜底；
  视频播起来之后的错误日志不再弹错误面板。
- **控制面板**：4 秒无操作自动收起（暂停时不收），菜单开着、输弹幕、拖进度条时不收；锁定后只剩一个解锁键。
  只有「暂停 → 播放」会重新计时——mpv 播放中会不停报缓冲进度，每次通知都重置的话面板永远收不起来。
- **转屏不重建**：竖屏 ↔ 横屏只是改约束（`PlayerPageBody`），播放器舞台不卸载，画面层不会黑一下。
- **退出**：按返回的那一下就暂停并把进度记下来；页面销毁时释放 mpv 内核，不会每进一次播放页漏一个实例。
- **手势**：单击显隐面板、双击暂停 / 播放、长按临时倍速、横滑快进（贴着屏幕边缘松手取消）、左半屏调亮度、右半屏调音量
  （起手时定左右，手指划过中线不会换），按音量键面板里的音量跟着变。
- **弹幕**：canvas_danmaku 单画布，按秒分桶投放，倍速播放不漏不重，seek 后清屏从新位置重投；暂停时弹幕也停。
  弹幕设置面板可以调字号、不透明度、显示区域、停留时长，开关顶部 / 滚动 / 底部、描边、跟随倍速。
- **菜单**：倍速（0.25–3.0）、画面比例（自动 / 裁切填充 / 拉伸填充 / 4:3，真正生效）、弹幕设置、视频详情、切换线路、
  复制网页版链接、定时关闭（15 / 30 / 60 分钟）。「快进 N 秒」按钮长按可以改秒数。

**启动耗时日志**：出画面后打一行 `[player] 进入到出画面 …｜接口 …｜内核：打开→加载 …，加载→上屏 …`，
再过 3 秒打一行流信息（编码 / 硬解 / 码率 / 下载速度），排查进页面慢时看 `adb logcat` 的这两行。
实测这台机器 HEVC 1080p 续播：接口约 0.3 秒，剩下的十几秒几乎全在**下载续播位置那一小段 HLS 分片**
（`hr-seek-demuxer-offset` 已从默认的 10 秒改成 0，少下一段；再往下就是站点带宽和分片大小，App 侧无法再压）。

`flutter test` 现在 97 个用例全绿，其中 70 个在 `test/player/`：内核状态、交互式 seek、弹幕投放、续播与进度、页面控制器、
封面垫层与「画面出来没有」的判定、舞台交互（面板显隐 / 锁定 / 横滑 / 纵滑），以及导出版式预览图的 `player_preview_test.dart`。
测试用假的播放内核（`test/player/support.dart`），不依赖 mpv 和平台通道。

**真机验证**：播放器功能已在用户手机上验证通过（2026-12-07），当前版本 `2.0.0 (2)`，安装包在工程根目录 `CYC-v2.0.0.apk`。

---

## 1. 技术选型：用 Flutter（结论）

**就是 Flutter。** Kazumi 本身就是 Flutter/Dart 项目（45k+ star，`language: Dart`，topics 里明写 `flutter`），照它的 UI 写法最省事的路径是同栈复刻，而不是跨语言翻译。

| 方案 | 结论 | 原因 |
|---|---|---|
| **Flutter 3.47 / Dart 3.13** | ✅ 本项目采用 | 与 Kazumi 同栈，可直接照搬它的页面结构、Material 3 主题、播放器壳层；一套代码可扩到 Windows/iOS；`media_kit`（libmpv，本项目播放器所用）生态成熟；HLS/弹幕/手势都有人趟过坑 |
| Kotlin + Jetpack Compose | 可行但不划算 | 原生体验最好，但 Kazumi 的 UI 要按 Compose 重写一遍；以后想出桌面版得再写一套 |
| React Native | 一般 | 视频播放器与弹幕层要自己写 JSI/原生桥，HLS 兼容性弱于 ExoPlayer 直挂 |
| UniApp / 套壳 WebView | 不推荐 | 站点是 SPA，套壳后播放器、弹幕、手势全部受限于 WebView；WebView 播 HEVC 还会踩“不支持该 HLS 编码”的坑 |

Kazumi 的技术栈（可作为参考对照）：`flutter_modular` 路由 + `mobx` 状态 + `dio` 网络 + `hive_ce` 存储 + `media_kit` 播放 + `canvas_danmaku` 弹幕 + `dynamic_color` 取色 + `xpath_selector` 规则引擎。

**关键差异**：Kazumi 面向“任意站点”，所以搞了 XPath 规则引擎；cycani.org 有固定 JSON API，不需要规则引擎，直接写死接口层即可——这也是为什么本工程的状态管理用 `provider` 就够，没必要上 mobx + 代码生成。

---

## 2. cycani.org 接口测绘（实测，非猜测）

站点是 Vite + React 的 SPA（`/assets/index-*.js`），所有数据走同源 JSON API。

- Base：`https://www.cycani.org/api/`
- 统一信封：`{"code":0,"msg":"","data":...}`，`code != 0` 即业务错误
- 必须/建议请求头：

```
Accept: application/json
X-App-Name: cyc_web
X-App-Version: cycweb
X-Time-Zone: Asia/Shanghai
Authorization: Bearer <token>   # 需登录的接口
```

### 已实测端点

| 用途 | 端点 | 鉴权 | 关键参数 / 说明 |
|---|---|---|---|
| 首页推荐 | `GET /index/recommend` | 否 | 返回区块数组，元素含 `name`、`zone_id`、`videos[]` |
| 放送时间表 | `GET /index/weekday[?weekday=1..7]` | 否 | 元素含 `weekday`、`videos[]` |
| 分区 + 筛选项 | `GET /video-zones` | 否 | `filters.categories[]`、`filters.years[]` |
| 分区列表 | `GET /videos?zone_id=&page=&page_size=&tag=&year=&order_by=` | 否 | **必须带 `zone_id`**，否则 400；分类参数是 `tag`（不是 `categories`）；`order_by` 只认 `update_time` / `hits` / `score`（传 `year` 会 400），固定从高到低；总数在 `pager.total` |
| 搜索 | `GET /videos/search?q=&page=&page_size=` | 否 | 参数名是 `q`（`keyword/wd/kw/title` 全部 400） |
| 排行榜 | `GET /ranks`、`GET /ranks/{id}/videos` | 否 | 榜单 id 1=TV番组、2=剧场番组 |
| 番剧详情 | `GET /videos/{id}` | 否 | `play_from[]` 是线路（`code/title/count`），`watch_progress` 是续播点 |
| 分集列表 | `GET /videos/{id}/sections?player_code=&page=&page_size=` | 否 | `page_size` 上限 100，需翻页拉全量；元素只有 `id/title` |
| **播放地址** | `GET /v2/sections/{sectionId}/play-url` | **要登录** | 返回 `{name,url}`；未登录固定 401 |
| 弹幕 | `GET /sections/{sectionId}/danmaku` | 否 | `items[]`：`content/time_point/mode/color` |
| 相关推荐 | `GET /videos/{id}/recommendations?limit=` | 否 | |
| 评论 | `GET /videos/{id}/comments?page=&page_size=` | 否 | |

> 上面这些约定都有 `test/api_contract_test.dart` 用假 Dio 钉着：`/videos` 必须发 `tag`/`order_by`、总数从 `pager.total` 读、进度按毫秒收发、分集按 pager 翻页。参数传错时站点会静默返回 200，只有契约测试能拦住。
| 登录 | `POST /auth/login {username,password}` | 否 | 返回 `{token, expires_at, user}` |
| 刷新令牌 | `POST /auth/refresh` | 是 | |
| 注册/验证码/改密 | `POST /v2/auth/register`、`/auth/send-code`、`/auth/reset-password` | 否 | 需邮箱验证码，App 内不做注册流程 |
| 用户信息 | `GET /user/me` | 是 | |
| 追番 | `GET/POST /user/favorites`、`POST /user/favorites/batch-delete` | 是 | |
| 历史 | `GET /user/histories`、`POST /user/histories/report` | 是 | `report` 体：`{section_id, progress, duration}`，**progress / duration 单位是毫秒**（Web 端按 `currentTime*1000` 上报，历史页显示时 `/1000`） |

### 三个必须知道的坑

1. **播放地址必须登录**。`/v2/sections/{id}/play-url` 无 token 直接 401，Web 端也因此强制登录。客户端只能复用用户自己的账号，没有匿名播放路径（这一点决定了 App 的产品形态：登录是必需项，不是可选项）。
2. **封面图走百度代理**：`https://gimg1.baidu.com/gimg/app=2001&src=img1.cycapp.org/...`，直连可用（实测 200 / image/jpeg），不需要额外鉴权头，`Image.network` 直接加载即可。
3. **HLS 无鉴权头要求**。站点 Web 播放器用 hls.js，`xhrSetup` 里 `withCredentials = false`，即播放直链不依赖 Cookie/Referer 校验。原生 ExoPlayer 直接挂 m3u8 即可（本工程仍附带了 `Referer/Origin` 头以求稳）。站点还提示过 HEVC 编码的兼容问题，个别 HEVC 源在软解设备上可能黑屏。

---

## 3. 工程结构

```
app/
├── lib/
│   ├── main.dart                 # 入口：初始化 Session/AppSettings，注入 Provider
│   ├── shell.dart                # 主框架：底部 NavigationBar（竖屏）/ NavigationRail（横屏）
│   ├── theme.dart                # Material 3 主题 + 种子色 + 动态取色；AppSettings（外观 / 播放 / 弹幕设置项）
│   ├── app_scope.dart            # Provider 取值快捷方法
│   ├── data/
│   │   ├── models.dart           # 站点字段 → 强类型模型的映射
│   │   ├── api.dart              # dio 封装：信封解包、Bearer 注入、401 自动 refresh 重试
│   │   ├── catalog_cache.dart    # 接口缓存（5 分钟 TTL + 并发单飞）
│   │   ├── cover_provider.dart   # 封面磁盘缓存（flutter_cache_manager）
│   │   └── resume_store.dart     # 本机续播记录（SharedPreferences，30 天）
│   ├── state/session.dart        # 登录态 + SharedPreferences 持久化（实现 TokenStore）
│   ├── kazumi/                   # 从 Kazumi 原样搬来的小部件：进度条、亮度 / 音量 HUD、时间格式化
│   ├── player/                   # 播放器：内核 → 控制器 → 舞台 → 页面逻辑（见「⑩ 播放器整体重写」）
│   │   ├── playback_engine.dart          # PlaybackEngine 抽象 + MediaKitEngine
│   │   ├── playback_controller.dart      # 播放状态（加载 / 进度 / 时长 / 音量 / 失败）
│   │   ├── seek_controller.dart          # 拖进度条、横滑快进这类交互式 seek
│   │   ├── panel_controller.dart         # 界面状态（面板显隐、HUD、手势进行到哪一步）
│   │   ├── danmaku_controller.dart       # 弹幕分桶与投放
│   │   ├── player_controller.dart        # 把上面几个组合起来，对外回答「播放器现在能做什么」
│   │   ├── video_page_controller.dart    # 分集 / 线路 / 取播放地址 / 续播 / 追番 / 发弹幕
│   │   ├── progress_recorder.dart        # 进度落盘与上报（节流 + flush）
│   │   ├── player_item.dart              # 舞台：画面 + 弹幕 + 点击层 + 面板 + 手势层
│   │   ├── player_item_panel.dart        # 顶栏 / 底栏 / 菜单 / HUD / 锁定键
│   │   ├── player_gesture_detector.dart  # 横滑快进、纵滑调亮度 / 音量
│   │   ├── player_transport_bar.dart     # 进度条 + 时间 + 播放控制的排布（窄屏 / 宽屏两套）
│   │   └── …                             # 弹幕设置、视频详情、定时关闭、选集面板等
│   ├── widgets/
│   │   ├── common.dart           # 封面卡 / 区块标题 / 空态 / 错误态 / 骨架屏
│   │   └── loading_indicator.dart
│   └── pages/
│       ├── home_page.dart        # 推荐：轮播 + 分区横滑列表
│       ├── timetable_page.dart   # 时间表：一周七天 + 类型 / 排序筛选
│       ├── category_page.dart    # 番剧目录：分区 + 分类/年份/排序筛选 + 上拉翻页；右上角 / 分区栏末尾进排行榜
│       ├── ranking_page.dart     # 排行榜：日/周/月/总榜 + TV/剧场榜单，名次列表
│       ├── search_page.dart      # 搜索：防抖提交 + 结果网格 + 翻页
│       ├── detail_page.dart      # 详情：封面头图、评分/年份/状态、简介、线路、选集、相关推荐
│       ├── player_page.dart      # 播放页：竖屏 16:9 + 选集，横屏 / 全屏占满；加载 / 错误 / 登录引导
│       ├── mine_page.dart        # 我的：观看足迹、历史、追番、设置入口
│       ├── appearance_settings_page.dart # 外观设置（深色模式 / 配色 / 动态取色 / OLED）
│       └── …                     # 登录 / 历史 / 追番 / 设置
├── test/player/                  # 播放器测试（假内核），见 support.dart
├── tool/probe.dart               # 接口联调脚本（dart run tool/probe.dart）
├── tool/serve_web.py             # 本地演示服务器：托管 Web 构建 + 把 /api 反代到站点（无 CORS 问题）
├── tool/shoot.py                 # Playwright 截图脚本（生成 docs/screenshots）
├── docs/screenshots/             # 真机同款 UI 的真实数据截图
└── android/                      # AGP 9.1 / Gradle 9.7.1 / Kotlin 2.4（Flutter 3.47 模板生成）
```

### 与 Kazumi UI 的对应关系

| Kazumi | 本工程 | 说明 |
|---|---|---|
| `pages/menu/menu.dart`（NavigationBar + NavigationRail 双布局） | `shell.dart` | 竖屏底部四 tab、横屏侧栏，横屏还带搜索 FAB |
| `pages/popular`（推荐） | `home_page.dart` | 顶部轮播 + 分区横滑列表 |
| `pages/timeline`（时间表） | `timetable_page.dart` | 一周七天的放送表 |
| `pages/info`（详情） | `detail_page.dart` | 大图头图 + 元信息 chips + 简介折叠 + 线路切换 + 选集网格 |
| `pages/video`（播放器）+ `player/*` | `pages/player_page.dart` + `player/*` | 版式和交互照搬：竖屏 16:9 + 选集面板、横屏全屏、自动隐藏的面板、手势、HUD |
| `pages/my` + 设置 | `mine_page.dart` + 登录页 | 账号、追番、历史、主题色 |
| `dynamic_color` 取色 | `theme.dart` 4 套种子色 | 规避 Flutter 3.47 里 `material_ui` 与 `flutter` 双 `ColorScheme` 类型冲突 |

---

## 4. 已经验证过的部分

`dart run tool/probe.dart`（跑的就是 App 的数据层，不是另写的脚本）：

```
推荐区块 2 个: TV番组(20), 剧场版(20)
  首部: 朱色假面 / 2026 / 评分 5.3 / 更新 9 / 封面 568525_ovn2M.jpg
时间表 7 天, 周一 7 部
分区 1 TV番组: 分类 36 个, 年份 47 个
分区 2 剧场番组: 分类 36 个, 年份 47 个
筛选结果 total=6 返回=6 首部=外星人姆姆
搜索 total=5: 剧场版 进击的巨人 完结篇 THE LAST ATTACK | ...
详情 战车椅子: 线路 CYC_Main(9)
  全量分集 9 集: 第01集 … 第09集
  弹幕 6 条, 首条 "他这边血的颜色怎么跟弹丸论破一样" @133.716s
  相关推荐 4: 无职转生 第三季 … | 尼古喵喵
  播放地址未登录 -> 请先登录后再继续操作。 (status=401)  ← 预期行为
```

`flutter analyze`：0 error / 0 warning（仅剩命名风格类 info）。

`flutter test`：97 个用例全绿（接口契约、接口缓存、模型映射与单位换算、加载指示器、按键反馈、排行榜解析、历史进度格式、设置持久化、超分档位应用，加上 `test/player/` 里的 70 个播放器用例）。

```
cd app
flutter test                          # 全量；会顺带重写 _recon/shots 下的预览图
flutter test test/player              # 只跑播放器
flutter test test/player/player_preview_test.dart
                                      # 导出播放器版式预览图到 _recon/shots/player-preview-*.png
```

---

## 5. 构建（本机实录）

```powershell
# 本机必须显式指定 JDK 17，PATH 里的 JDK 25 会让 Gradle 的 Kotlin DSL 编译失败
$env:JAVA_HOME = '<你的 JDK 17 目录>'
$env:Path = "$env:JAVA_HOME\bin;$env:Path"

cd <仓库根>\app
flutter build apk --release --target-platform android-arm64
# 产物：build\app\outputs\flutter-apk\app-release.apk
#       37.1MB · 只含 arm64-v8a（官方 libmpv + Anime4K 着色器）· minSdk 24 / targetSdk 36 · 正式签名

# 真机调试
adb install -r build\app\outputs\flutter-apk\app-release.apk
```

签名配置（`android/key.properties`，本地保存，切勿提交）：

```properties
storeFile=<你的 keystore 路径>.jks
storePassword=******
keyAlias=<你的别名>
keyPassword=******
```

`android/app/build.gradle.kts` 已读取该文件并把 `release` 的 signingConfig 指向它；文件缺失时自动退回 debug 签名，不会让构建失败。

**本机踩到的坑（已修）**：`~/.gradle/wrapper/dists/gradle-9.3.1-all` 这个发行版在本机跑 Kotlin DSL 会整体报
`Unresolved reference 'run'/'file'/'plugins'`、`Settings_gradle.<init>` 之类的脚本编译错误（清缓存、换 JDK 都无效）。
解决办法是把 wrapper 钉到本机可用的 **Gradle 9.7.1**：

```properties
# app/android/gradle/wrapper/gradle-wrapper.properties
distributionUrl=https\://services.gradle.org/distributions/gradle-9.7.1-bin.zip
```

另外 `AndroidManifest.xml` 补了 `INTERNET / ACCESS_NETWORK_STATE / WAKE_LOCK` 权限和 `usesCleartextTraffic="true"`
（Flutter 模板只在 debug manifest 里声明 INTERNET，release 包不加会直接断网）。

---

## 6. 后续可加（按性价比排序）

1. **登录态强校验**：目前 401 会清 token；可再加“启动时静默刷新 + 过期前主动 refresh”。
2. **播放地址缓存与失效重取**：直链可能带时效签名，播放失败时自动重新 `play-url` 一次。
3. **WebView 嗅探兜底**：Kazumi 的套路——直链接不到时用 `flutter_inappwebview` 打开站点播放页，拦截 m3u8 请求取地址（对签名/加密更强的源很有效）。
4. **下载与投屏**：分段下载 m3u8 → 本地合并；DLNA 投屏（Kazumi 用 `dlna_dart`）。
5. **弹幕增强**：字号、不透明度、显示区域、停留时长、顶部 / 滚动 / 底部开关都已经能调，可以再补屏蔽词、关键词高亮。
6. **超分辨率**：内核已经是 `media_kit`（libmpv），Kazumi 的 Anime4K 做法可以照着搬。
7. **画中画、截图**：Kazumi 有画中画和截图面板，`player/player_item_surface.dart` 里接 `Video` 的地方可以直接加。
8. **卡顿检测**：连续缓冲超过几秒时提示「切换线路」，现在只有加载阶段的超时兜底。
9. **规则化解析层**：如果以后要接更多站点，把接口层抽象成“站点适配器”，再抄 Kazumi 的 XPath 规则引擎。

---

## 7. 边界说明

- 本工程是**客户端**：所有番剧数据、播放地址、账号体系都来自 cycani.org 站方接口，App 不存储、不分发视频文件，也不绕过站方的登录与权限判定（`play-url` 全程走用户自己的 token）。
- 站方接口是 Web 端私有协议，随时可能改字段或加签名；接口层已集中在一个文件（`lib/data/api.dart`），改动成本可控。
- 若要上架分发，需自行评估站方服务条款与内容授权；技术上建议保持“可切换数据源”的架构。
