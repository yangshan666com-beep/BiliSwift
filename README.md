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

手动构建与源码打包可分别使用以下命令。手动构建生成的应用在 `$work/DerivedData/Build/Products/Release`。打包脚本使用 Python 3 标准库，按白名单输出项目根目录的 `BiliSwift-Source.zip`，不会附带编译产物、用户设置、缓存、实测媒体或本地等级矢量图。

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
| 首页 | 工具栏保留粉色文字标识和系统搜索框。默认窗口 1280 × 820 点，常规字号四列，按可用宽度和字号调整，最多五列。刷新先出现固定比例占位，再填入文字和封面。 |
| 搜索 | 顶栏输入会获取建议，选中建议或按回车执行搜索。⌘K 或悬浮放大镜展开带热搜、历史和建议的面板，Esc 收起。⌘R 刷新当前页。悬浮组另有刷新和回到顶部。 |
| 浏览 | 侧栏包含推荐、动态、番剧、直播、热门、排行榜及分区。热门内保留每周必看等入口。返回键先处理当前导航栈，再回到上一个栏目。 |
| 侧栏 | ⌘, 打开「侧栏」，可显示或隐藏、排序及恢复默认，包含历史、投稿、我的追番、收藏夹、稍后再看、消息和点映会。头像上方竖排投稿、私信、夜间或浅色模式、设置，可整组关闭。投稿打开网页创作中心。 |
| 账号 | ⌘⇧L 扫码，⌘⇧R 刷新账号。底部头像和「我的」进入个人中心。个人资料、稿件、动态、嵌套转发、关注、收藏、追番、历史和稍后再看均读取网页接口。无有效会话时提示登录或重试。 |
| 私信与通知 | 信封进入私信收件箱，打开会话可查看记录。地球按钮用默认浏览器打开私信网页，回复在网页完成。「回复我的」「@我的」「收到的赞」有独立入口。 |
| 卡片 | 悬停时轻微放大，右上时钟可添加或取消稍后再看。操作期间阻止重复提交，失败保留原状态。点击其余区域打开独立窗口，可拖移、缩放和使用系统窗口按钮。 |
| 视频 | 默认显示简介，右侧可切换评论。相关推荐、分 P 或合集共用同一个视频会话，左上角返回键依播放顺序回退。多集列表按 40 项分组，可定位当前集。 |
| 播放 | 单击画面或按空格切换，左右键跳转 5 秒，编辑文字时由输入框处理。支持可用的 DASH 或 MP4、清晰度、倍速、音量、字幕、弹幕。进度条可预览和拖动，等待 seek 完成期间保留最新目标。 |
| 全屏 | F、双击或独立圆形按钮进入原生全屏空间。Esc 和 F 可退出。上沿由系统控制窗口按钮显示。播放中移动鼠标呼出控制栏，静置约 3.5 秒自动隐藏。详情窗的绿色按钮控制整个详情窗口。 |
| 互动 | 单击点赞，长按约 1.2 秒或点一键三连。三个独立圆形按钮选中时粉色由内向外填充，图标轻微缩放。登录后的点赞、投币、收藏、评论和三连会提交真实操作，投币及三连可能消耗硬币。 |
| 内容偏好 | 在「内容」独立开启关键词和创作推广过滤。按标题、分区、可用标签和明确推广字段过滤首页及相关推荐。关闭保留关键词，不影响主动搜索、历史与收藏。缺少标签或推广标记时可能漏筛。 |
| 点映会 | 点映入口和新公告提醒分别在「侧栏」「内容」开启。来源为大会员官方话题及账号动态。首次同步只建立基线，应用运行期间约每 15 分钟检查。新近公告可显示原图、标题、发布时间和正文，播放期间延后。场次、资格、票务及报名是否开放以官方原文为准。 |

## 设置与默认值

⌘, 打开原生设置窗口。以下初始比例同时用于新安装和恢复界面默认值。已保存的旧设置会继续使用。全局字号范围为 90% 至 130%，各区域为 85% 至 130%。各区域在全局字号基础上独立缩放。

| 设置 | 全局 | 预览文字 | 预览图标 | 顶栏 | 视频 | 评论 | 简介 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 默认 | 100% | 115% | 105% | 100% | 100% | 110% | 110% |

- 「通用」可设置视频窗口单独深色、浅色或跟随主窗。默认跟随。默认开启可用字幕，关闭后仍可在单个视频中手动选择。无可用字幕时不会沿用上一条视频的字幕。
- 「界面」含主题色、首页靠右搜索框或居中长栏、悬浮按钮四角位置、大小、不透明度、通透或主题色预设、搜索背景模糊、动画开关和速率。默认哔哩粉 `#FB7299`，速率保持 1.0 倍。系统「减少动态效果」也会生效。系统空间动画由 macOS 调度。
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

动画使用真实屏幕坐标，关闭时重新测量原卡片和实际视频区域。切屏、来源卡片消失或不再充分可见时直接关闭以避免缩回其他位置。滚动阶段减少悬停预取，封面在后台按显示尺寸解码，缓存按字节成本淘汰。清晰度更换和连续定位均检查当前播放项身份及请求顺序。B 站接口发生变化时，先为对应服务添加匿名响应样本，再检查解码、错误状态和 UI。避免把真实登录响应或媒体签名地址提交到项目。

## 回归测试

先按上文构建并保留 `$work/DerivedData`。默认单元测试使用本地样本。打开 `BILI_LIVE_AUDIT` 后会额外请求真实公开接口，结果受网络、地区、接口策略和节目状态影响。播放测试可替换为两个可公开播放的 BV 号。账号回归需要这台 Mac 已登录，使用内存会话读取账号数据，未登录会标记跳过，涉及写操作的验证使用模拟服务。

```sh
swift test --package-path Packages/BiliCore --scratch-path "$work/tests" -c release
BILI_LIVE_AUDIT=1 swift test --package-path Packages/BiliCore --scratch-path "$work/tests" -c release
bash Tests/playback-smoke.sh "$work/DerivedData" BV1YdSjzCEtz BV1iMUYzdEBM
bash Tests/account-smoke.sh "$work/DerivedData"
bash Tests/experience-smoke.sh "$work/DerivedData" "$work/check" history
```

窗口回归使用独立测试应用和匿名会话，Release 不含这些测试入口。`history` 测播放历史，`geometry` 测窗口定位，`full` 测两次 Esc，`green` 测绿色按钮，`edge` 测评论输入，`samples` 测设置及进度条，`discovery` 测首页，`sidebarcheck` 测底部快捷项，`events` 手动展示实际历史公告，`reactions` 检查模拟互动。桌面须解锁，测试时保持前台并避免移动鼠标。

如需逐帧复测，系统可能要求屏幕录制权限。ScreenCaptureKit 仅录测试应用，不录声音和其他应用。分析工具另需 Python 3、NumPy 和 OpenCV。部分像素区域按 1512 × 982 点、默认窗口校准，换屏后应重新校准。

```sh
tests="$PWD/Tests"
bash Tests/record-experience.sh "$work/DerivedData" "$work/windows" windows
bash Tests/record-experience.sh "$work/DerivedData" "$work/interface" interface
(cd "$work/windows" && python3 "$tests/MeasureTransitions.py" GeometryScreen Trail SpaceScreen Green)
(cd "$work/interface" && python3 "$tests/MeasureFeed.py" Browse && \
  python3 "$tests/MeasureHover.py" Hover && python3 "$tests/MeasureReactions.py" Pink --radial)
```

## 本轮修复、实测及限制

本轮调整了全屏退出和标题栏按钮、视频返回历史、拖动定位与字幕、推荐加载顺序、悬浮按钮、两种搜索栏与建议、互动动画、侧栏和默认比例。个人资料、收藏夹封面、转发动态与消息入口使用实际数据。已在 Apple 芯片 Mac 上测试公开接口、真实匿名播放、登录只读数据、多个窗口宽度、连续跳转、卡片归位与全屏。19 项 Swift Testing 测试通过，联网审计含 36 个检查点。6 个视频的位置回归包含移动、改尺寸及滚动。首页 960、1177、1280、1440 点分别测得 3、4、4、5 列。采样不支持承诺全程 120 Hz。

应用内事件测试不能完全覆盖实体键盘、系统顶边热区、多屏和所有 macOS 版本。切换到其他应用会影响前台焦点和控件计时。未对官方客户端进行自动化速度对照，未提交真实投币、三连、私信或稍后再看写入。未观察到新的实时点映推送。接口没有稳定提供独立的在售场次清单，提醒仅覆盖官方公开内容，正文里的时间和配图以原帖为准。

## 数据与资源说明

- 会话使用应用沙盒内的 `Application Support/BiliSwift/cookies.json` 和 UserDefaults。文件写入后权限设为 0600，不使用系统钥匙串。数据没有额外加密，勿对外分享沙盒目录。登录播放时可能按站点规则记录观看历史。
- 源码包只含源码、工程、构建与测试工具、原创图形和必要配置。测试中存在示例字符串与协议测试向量，不包含用户 Cookie、账号文件或个人密钥。应用使用沙盒和出站联网权限。
- Dock 与 Finder 使用原创分层小电视图标。首页以系统圆体排印粉色 bilibili 字样。未确认官方 Logo、应用图标及本地等级图形的再分发权。工作区本机版沿用原项目已有的等级矢量图，源码包不附带这些图，编译后自动以真实等级文字及硬核会员标记显示。因此两种构建的等级外观及文件哈希会不同。
