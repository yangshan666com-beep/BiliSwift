# BiliSwift

BiliSwift 是面向 Apple 芯片 Mac 的第三方哔哩哔哩客户端，最低系统为 macOS 26.0。项目使用 Swift 6、SwiftUI、AppKit、AVFoundation 和本地 Swift 包 BiliCore。应用只构建 macOS 目标。

已有应用时双击 `Build/BiliSwift.app`。从源码压缩包开始时，先按下文构建。原工作区的 `Verification/Latest/REPORT.md` 保存带录屏和测量表的本机回归记录。压缩包中不附带任何账号运行数据或录屏。

## 构建、运行与打包

需要 Apple 芯片 Mac、完整 Xcode、macOS 26 或更新版本的 SDK、Swift 6.2 或更高版本工具链。工程启用了 Swift 6 语言模式和完整并发检查。Xcode 须已完成初次启动和组件安装。实际验证环境为 macOS 27.4、Xcode 27.3。没有远端 Swift 包、CocoaPods 或必须填写的开发者密钥。

解压 `BiliSwift-Source.zip`，终端进入解压后的 `BiliSwift` 文件夹。首次构建前可用 `xcodebuild -version` 和 `xcrun swiftc --version` 确认当前工具链。

```sh
bash Scripts/build-release.sh
open Build/BiliSwift.app
```

脚本指定共享方案 `BiliSwift`、Release、`arm64` 和本地临时签名。默认在临时目录编译，校验架构和签名后整体替换目标应用，结束时清理中间文件。若正在使用旧版，退出后再运行新包。直接用 Xcode 时打开 `BiliSwift.xcodeproj`，选择 BiliSwift 与「我的 Mac」。需要保留测试用中间产物时，用以下命令代替上面的构建命令。

```sh
work="$(mktemp -d)"
bash Scripts/build-release.sh "$work/DerivedData"
codesign --verify --deep --strict --verbose=2 Build/BiliSwift.app
lipo -archs Build/BiliSwift.app/Contents/MacOS/BiliSwift
```

手动构建与源码打包可分别使用以下命令。手动构建生成的应用在 `$work/DerivedData/Build/Products/Release`。打包脚本使用 Python 3 标准库，按白名单输出项目根目录的 `BiliSwift-Source.zip`，不会附带编译产物、用户设置、缓存、实测媒体、本地等级矢量图或首页字标资源。

```sh
xcodebuild -project BiliSwift.xcodeproj -scheme BiliSwift -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath "$work/DerivedData" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES build
python3 Scripts/package-source.py
unzip -tq BiliSwift-Source.zip
ditto -x -k BiliSwift-Source.zip "$work/source"
(cd "$work/source/BiliSwift" && bash Scripts/build-release.sh)
```

默认签名供本机运行，没有分发证书或 Apple 公证。需要交付给其他机器时，应按实际分发渠道配置签名、公证并核对图形资源权限。

## 入口和操作

| 场景 | 操作与行为 |
| --- | --- |
| 首页 | 工具栏保留粉色文字标识和系统搜索框。默认窗口 1280 × 820 点，常规字号四列，按可用宽度和字号调整，最多五列。刷新先出现固定比例占位，再填入文字和封面。切换列表时首屏卡片依次淡入并轻微上移，后续滚动的卡片不排队。 |
| 搜索 | 首页和搜索页使用全站搜索。顶栏输入有建议，⌘K 或悬浮放大镜可展开搜索。栏目内输入即显示结果，可以直接点击。收藏夹首页同时查文件夹名与全部收藏的视频，进入单个收藏夹后只查该夹。已载入的视频和 UP 主本地先匹配，远端按需分页。番剧、国创、电影和纪录片调用站内媒体搜索，分类无结果时补查综合搜索。私信、通知、历史、投稿、追番等筛选当前页已载入的内容。返回或换页会清除上一页的筛选。Esc 收起，⌘R 刷新当前页。「我的」首页隐藏悬浮组。 |
| 浏览 | 侧栏包含推荐、动态、番剧、直播、热门、排行榜及分区。热门内保留每周必看等入口。返回键先处理当前导航栈，再回到上一个栏目。 |
| 侧栏 | ⌘, 打开「侧栏」，可显示或隐藏、排序及恢复默认，包含历史、投稿、我的追番、收藏夹、稍后再看、消息和点映会。头像上方竖排投稿、私信、夜间或浅色模式、设置，可整组关闭。投稿打开网页创作中心。 |
| 账号 | ⌘⇧L 扫码，⌘⇧R 刷新账号。头像和「我的」进入个人中心。「其他」内可刷新账号、清理图片缓存、打开设置和退出登录。个人资料、稿件、动态、嵌套转发、关注、收藏、历史和稍后再看均读取网页接口。 |
| 我的追番 | 在侧栏设置中勾选。仅列出账号追番，显示新集摘要、更新时间和个人进度。列表未给出时间时读取对应番剧的分集发布时间，无数据时提示。 |
| 私信与通知 | 信封进入私信收件箱，打开会话可查看记录。地球按钮用默认浏览器打开私信或系统通知网页，回复在网页完成。「回复我的」「@我的」「收到的赞」有独立入口。 |
| 卡片 | 悬停时轻微放大，右上时钟可添加或取消稍后再看。操作期间阻止重复提交，失败保留原状态。点击其余区域打开独立窗口，可拖移、缩放和使用系统窗口按钮。 |
| 视频 | 默认显示简介，可点按或拖动切换评论。相关推荐、分 P 和合集共用播放会话。返回时恢复之前的时间和播放或暂停状态，重新连接画面层。暂停后在左侧向下滚动可收拢视频和播放条，向上滚动或继续播放可恢复。 |
| 播放 | 单击画面或按空格切换，左右键跳转 5 秒，编辑文字时由输入框处理。支持可用的 DASH 或 MP4、清晰度、倍速、音量、字幕、弹幕。进度条可预览和拖动，等待 seek 完成期间保留最新目标。 |
| 全屏 | F、双击或独立圆形按钮进入原生全屏空间。Esc 和 F 可退出。上沿由系统控制窗口按钮显示。鼠标移到下缘可呼出控制栏，上移收起。拖动和操作选项期间保留。全屏播放条有独立弹幕开关。详情窗的绿色按钮控制整个详情窗口。 |
| 互动 | 单击点赞，长按点赞约 1.2 秒触发三连。三个独立圆形按钮选中时粉色由内向外填充，图标轻微缩放。登录后的点赞、投币、收藏、评论和三连会提交真实操作，投币及三连可能消耗硬币。 |
| 内容偏好 | 在「内容」独立开启关键词和创作推广过滤。按标题、分区、可用标签和明确推广字段过滤首页及相关推荐。关闭保留关键词，不影响主动搜索、历史与收藏。缺少标签或推广标记时可能漏筛。 |
| 点映会 | 在「内容」中分别设置提醒和常驻入口，也可在「侧栏」调整入口。首次同步只建立基线，此后约每 15 分钟检查。发现最近七天发布的新公告时，本次会话保留临时入口，在首页由该入口展开海报和原文，播放期间延后。列表和提醒共用单层玻璃详情，横图在上、竖图在左，正文可滚动。点击右上角圆形叉号、背景或按 Esc 收起。 |

## 设置与默认值

⌘, 打开原生设置窗口。以下初始比例同时用于新安装和恢复界面默认值。已保存的旧设置会继续使用。全局字号范围为 90% 至 130%，各区域为 85% 至 130%。各区域在全局字号基础上独立缩放。

| 设置 | 全局 | 预览文字 | 预览图标 | 顶栏 | 视频 | 评论 | 简介 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 默认 | 100% | 115% | 105% | 100% | 100% | 110% | 110% |

- 「通用」可设置视频窗口单独深色、浅色或跟随主窗。默认跟随。触控板反馈默认开启，拖时间轴和分档滑块时按区间触发，关闭后停止应用发出的触觉反馈。默认开启可用字幕，关闭后仍可在单个视频中手动选择。无可用字幕时不会沿用上一条视频的字幕。
- 「界面」含主题色、首页靠右搜索框或居中长栏、悬浮按钮四角位置、大小、不透明度、通透或主题色预设、三个按钮共用的清晰或常规玻璃、独立的搜索背景模糊、动画开关和速率。默认哔哩粉 `#FB7299`，速率保持 1.0 倍。系统「减少动态效果」也会生效。系统空间动画由 macOS 调度。
- 「播放」中播放条默认普通播放键，画面与卡片提示默认无色玻璃小电视，样式分别保存。进度默认在画面下方的控制栏，可切换为画面内下缘悬停模式。进度预览取决于该视频分 P 是否提供缩略图。
- 「文字」「弹幕」分别控制界面文字和弹幕参数。恢复界面默认值保留账号、内容过滤、字幕和侧栏排序。

## 架构与维护

| 目录或文件 | 职责 |
| --- | --- |
| `BiliSwiftApp/BiliSwiftApp.swift`、`Features/RootTabView.swift` | 主窗、设置场景、原生命令与各频道导航栈。 |
| `BiliSwiftApp/Core` | AppStore 管理会话、导航历史、账号与稍后再看状态。InterfacePreferences 持久化外观和内容偏好，BiliMotion 统一应用动画。 |
| `BiliSwiftApp/Components` | 共享视频卡片、图片降采样与缓存、悬浮搜索、页面动作和选集控件。 |
| `BiliSwiftApp/Features/Discover` | 首页惰性网格、去重与刷新请求版本、分页、滚动位置、搜索建议。 |
| `BiliSwiftApp/Features/VideoDetail` | HeroVideoOverlayView 与 WatchTransitionView 管理窗口、卡片定位和动画。VideoDetailView、CommentSectionView、BiliTripleActionBar 负责详情、评论和互动。 |
| `BiliSwiftApp/Player` | BiliPlayerController 管理单一播放权、清晰度切换、进度、字幕及失效请求。BiliFullscreenPlayerManager 管理原生 Space、键盘事件及返回。其余组件管理视频层、预览、控制栏和弹幕。 |
| `BiliSwiftApp/Features/Library` | 个人主页、收藏、消息、设置、侧栏和点映提醒。 |
| `Packages/BiliCore` | 本地 Swift 包。Models、Networking、Services、Player、Utilities 包含网页端数据模型、会话、媒体资源加载和解析。 |
| `Tests`、`Scripts` | 原生窗口、账号、播放回归与逐帧测量工具，构建和打包脚本。 |
| `project.yml`、`BiliSwift.xcodeproj` | 工程配置与已生成的共享方案。增删源文件或调整目标时可使用 XcodeGen 执行 `xcodegen generate`，同时检查打包白名单。普通编译不依赖 XcodeGen。 |

动画使用真实屏幕坐标，关闭时重新测量原卡片和实际视频区域。切屏、来源卡片消失或不再充分可见时直接关闭以避免缩回其他位置。首页只在滚动时用显示链接采集原生滚动位置，停止后恢复悬停。图片请求按地址去重，最多并行处理六项，封面在后台按显示尺寸解码。解码缓存按字节成本淘汰。清晰度更换和连续定位均检查当前播放项身份及请求顺序。B 站接口发生变化时，先为对应服务添加匿名响应样本，再检查解码、错误状态和 UI。避免把真实登录响应或媒体签名地址提交到项目。

## 回归测试

先按上文构建并保留 `$work/DerivedData`。默认单元测试使用本地样本。打开 `BILI_LIVE_AUDIT` 后会额外请求真实公开接口，结果受网络、地区、接口策略和节目状态影响。播放测试可替换为两个可公开播放的 BV 号。账号回归需要这台 Mac 已登录，使用内存会话读取账号数据，未登录会标记跳过，涉及写操作的验证使用模拟服务。

```sh
swift test --package-path Packages/BiliCore --scratch-path "$work/tests" -c release
BILI_LIVE_AUDIT=1 swift test --package-path Packages/BiliCore --scratch-path "$work/tests" -c release
bash Tests/playback-smoke.sh "$work/DerivedData" BV1YdSjzCEtz BV1iMUYzdEBM
bash Tests/account-smoke.sh "$work/DerivedData"
bash Tests/experience-smoke.sh "$work/DerivedData" "$work/check" history
```

窗口回归使用独立测试应用和匿名会话，Release 不含这些测试入口。`history` 测播放历史，`geometry` 测窗口定位，`full` 测两次 Esc，`green` 测绿色按钮，`edge` 测暂停折叠及评论输入，`samples` 测设置及进度条，`discovery` 测首页，`wheel` 测三种窗口宽度的滚轮事件，`paced` 尝试每秒派发 120 次，`tabs` 测分段点击和拖动，`folders` 用本地样本验证实时跨夹搜索、单夹去重和嵌套返回，`lookups` 通过真实搜索、点击和返回验证番剧选集，`sidebarcheck` 测底部快捷项，`events` 用历史公告模拟新增、常驻、临时展示和去重，`reactions` 检查模拟互动。桌面须解锁，测试时保持前台并避免移动鼠标。

如需逐帧复测，系统可能要求屏幕录制权限。ScreenCaptureKit 仅录测试应用，不录声音和其他应用。分析工具另需 Python 3、NumPy 和 OpenCV。部分像素区域按 1512 × 982 点、默认窗口校准，换屏后应重新校准。

```sh
tests="$PWD/Tests"
bash Tests/record-experience.sh "$work/DerivedData" "$work/windows" windows
bash Tests/record-experience.sh "$work/DerivedData" "$work/interface" interface
(cd "$work/windows" && python3 "$tests/MeasureTransitions.py" GeometryScreen Trail SpaceScreen Green Paused)
(cd "$work/windows" && python3 "$tests/MeasureCorners.py" GeometryScreen)
(cd "$work/windows" && python3 "$tests/MeasureHistory.py" Trail)
(cd "$work/interface" && python3 "$tests/MeasureFeed.py" Browse Wheel && \
  python3 "$tests/MeasureHover.py" Hover && python3 "$tests/MeasureReactions.py" Pink --radial)
```

## 本轮修复、实测及限制

本轮调整了全屏焦点和退出时机、播放层重绑、暂停滚动、玻璃按钮材质、分段动效、栏目搜索、侧栏追番和点映提醒。在 Apple 芯片 Mac 上运行了 21 项 Swift Testing 测试，联网审计含 37 个检查点。首页 960、1177、1280、1440 点分别测得 3、4、4、5 列。三种窗口宽度的滚轮事件回归在录屏中测得约 106 到 110 次画面更新每秒，最长间隔 25 毫秒，仍有掉帧。此数据反映测试场景，不能据此承诺全程 120 Hz。

番剧页直接输入「明日方舟焰曙黎明」后，补查系列名并按标题相似度排序。实测返回《明日方舟：焰烬曙明》和中配版，点击第一项能看到 10 条正片，另有 9 条带预告标识的内容。实际条数以站点返回为准。正片、分 P 和合集使用一层外框与浅粉胶囊，按编号滚动定位。简介与评论共用滑动区域，防止首次切换时头像与评论区重叠。点映弹层根据真实图片尺寸排版。

只读测试查询「直到」取得跨收藏夹的视频结果，也获取到真实追番时间和 6 个非空收藏夹的封面。收藏夹详情曾正常显示，重复测试中也遇到服务器 412 限制。遇到限制时可稍后重试或打开官方网页。离线用例另行检查筛选、刷新和逐层返回。一次联网审计遇到个人空间接口限制，最终复测通过。点映提醒使用真实历史公告回放，活动日期、场次和报名资格以官方原文为准。

同一套界面的独立测试进程在前台通过了两次全屏 Esc 退出、评论输入焦点、播放历史逐级返回和暂停折叠。6 次不同位置的窗口进出测得回落偏差均为 0 像素。另查 9 个视频历史检查点的 380 帧，没有持续黑屏。账号测试共 60 条通过，含隔离的稍后再看写入与字幕模拟。播放测试 35 条通过，含 360p 与 480p 切换以及连续定位。

应用内事件测试不能完全覆盖实体键盘、系统顶边热区、多屏、触控板的实际震感和所有 macOS 版本。切换到其他应用会影响前台焦点和控件计时。未对官方客户端进行自动化速度对照，未提交真实投币、三连、私信或稍后再看写入。未观察到新的实时点映推送。接口没有稳定提供独立的在售场次清单，提醒仅覆盖官方公开内容，正文里的时间和配图以原帖为准。

## 数据与资源说明

- 会话使用应用沙盒内的 `Application Support/BiliSwift/cookies.json` 和 UserDefaults。文件写入后权限设为 0600，不使用系统钥匙串。数据没有额外加密，勿对外分享沙盒目录。登录播放时可能按站点规则记录观看历史。
- 源码包只含源码、工程、构建与测试工具、原创图形和必要配置。测试中存在示例字符串与协议测试向量，不包含用户 Cookie、账号文件或个人密钥。应用使用沙盒和出站联网权限。
- Dock 与 Finder 使用原创分层小电视图标。本机首页使用按用户提供的图四重绘的粉色矢量字标，等级沿用原工程的图形。未确认品牌字标及等级图形的再分发权，这两个资源集仅限本地工程。源码包编译时自动回退到圆体 bilibili 文字、实际等级和硬核会员标记。因此两种构建的字标、等级外观及文件哈希会不同。
