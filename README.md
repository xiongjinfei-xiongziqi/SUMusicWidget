# SUMusicWidget · BMW 三列 CarPlay 智能座舱版

基于 [Dcsyhi1998/SUMusicWidget](https://github.com/Dcsyhi1998/SUMusicWidget) 二次开发的 **Airaw 原生 CarPlay 小组件**，面向 BMW 车主的透明三列座舱布局：左侧车辆数据与车图、中间音乐与实时歌词、右侧天气与日期。

- **当前版本**：`v10.24`（最新 deb：`packages/com.sugiuta.sumusicwidget_10.24_iphoneos-arm64.deb`）
- **目标环境**：iPhone 14 Pro Max / iOS 16.2 / Dopamine + TrollStore（rootless `/var/jb`）
- **UI 风格**：「青墨暮夜」透明底，所有线条图标 Core Graphics 原生绘制，不贴整张效果图
- **浏览器预览**：[Preview/ThreeColumn-Preview.html](Preview/ThreeColumn-Preview.html)（零外部依赖，可交互体验双态切换、车图轮播、待机与自动播放）

> 开源前请留意：本仓库包含第三方素材与脚本（`Assets/bmw-linker-airaw.scriptable` 基于 bmw-linker 改造，`Resources/bmw.png`、`Preview/cars30/` 为 BMW 车辆抠图）。分发时请遵守各自原始授权，BMW 商标与车辆图像仅用于个人设备美化，与 BMW AG 无关。

---

## 1. 三列布局总览

按 `1080 × 512` 参考网格比例自适应 Airaw 内任意拖动尺寸，背景完全透明以透出 CarPlay 壁纸。

| 列 | 内容 | 数据来源 |
|---|---|---|
| **第一列（左）** | BMW 车图（点击/上下滑切换，左出右进动画）+ 叠加车辆数据：油量/电量、续航、总里程、平均油耗、前后胎压、门窗/告警、`ALL GOOD`、时间 | Scriptable 桥接 JSON（`airaw_bridge.json`） |
| **第二列（中）** | 歌词态 / 专辑态双态（**默认歌词态**）：5 行在线 LRC 实时歌词、底部「无底色播放按钮 - 歌曲名 - 作者 - 44px 圆形专辑图」；无音频时显示待机文案并支持一键/自动起播 | MediaRemote + 网易云公开 LRC 接口 |
| **第三列（右）** | 天气图标、天气状况、城市、温度、高低温、风速、实时时钟、星期、农历 | Open-Meteo（自动定位，无需 API Key）+ 系统日期 |

### 第一列 BMW 车辆数据桥接

Scriptable 把车辆数据存在私有 Keychain（`<vin>VIN_MY_BMW_VEHICLE_DATA`），Airaw 原生组件跑在 SpringBoard/CarPlay 进程，没有 Scriptable 的 Keychain 权限，**无法直接读取**。方案是桥接脚本：

1. 导入改造版脚本 `Assets/bmw-linker-airaw.scriptable` 到 Scriptable（通过文件 App / 分享面板打开）。脚本在原 bmw-linker 基础上增加约 30 行导出代码，**登录状态与配置全部保留在 Keychain 与 LSP 配置中**；版本号改为 `99.0.0-airaw`，避免自动更新覆盖注入代码。
2. 每次小组件刷新时，脚本把车辆数据写到沙盒 `Documents/LSP/airaw_bridge.json`：电量/油量百分比、续航、里程、剩余油量、平均油耗、前后胎压、告警（胎压/车门/车窗）等。
3. 原生组件通过 `Shared/SUBMWBridge.m` 扫描各 App 容器定位该相对路径并读取（兼容 rootless / rootful 与 iCloud 容器），每 30 秒刷新一次，加载后发 Darwin 通知，无需 respring。

> **时效说明**：数据新鲜度取决于 Scriptable 小组件刷新频率（iOS WidgetKit 通常几十分钟一次）。油量、电量、里程等慢变数据完全够用，实时车门/车窗状态会有延迟，这是 Scriptable 机制限制而非组件 bug。桥接文件找不到时第一列只显示车图，不影响其它两列。

### 告警色规则

| 指标 | 阈值 | 表现 |
|---|---|---|
| 续航 | `< 100 km` | 数字变红 |
| 油量 | `< 30%` | 油量条变红 |
| 胎压 | 任一 `< 2.2 bar` | 对应数字与轮位胶囊变红（前后左右独立） |
| 平均油耗 | `> 10 L/100km` | 数字变红 |

---

## 2. 近期新增功能（v10.8 → v10.24）

### 2.1 车图轮播与持久化

| 功能 | 版本 | 说明 |
|---|---|---|
| 目录车图 + 点击换图 | v8.1 | 把 `png/jpg/jpeg/heic` 放入 `Images/`，点击车图即可按自然文件名顺序切换；内置绿色 BMW `bmw.png` 恒为第 0 张 |
| 左出右进驶入动画 | v10.8 | 点击车图时旧车 0.42s 向左驶出、新车 0.46s 从右驶入，不再淡入淡出；`photoColumn.clipsToBounds=YES` 防止越界到第二列，连点可取消重入 |
| 30 张精选车图 | v10.8 | `Preview/cars30/` 收录 30 张 900×382 抠图，预览页双缓冲 + Web Animations API 丝滑切换 |
| **车图选择持久化** | **v10.19** | 每次切图把**文件名**写入 `selected_car.txt`（内置图记 `__default__`），CarPlay 重连 / Airaw 重建 widget 后按文件名恢复上次选中的图片；按文件名而非索引保存，目录新增或重排都不会错位 |

### 2.2 第二列：歌词、双态与待机

| 功能 | 版本 | 说明 |
|---|---|---|
| 设置页预览音乐实时刷新 | v10.9 | 复用 1 秒 `refreshTimer` 主动 `playerStatus + axs_pollNowPlayingInfo`，解决设置页预览宿主收不到 MediaRemote 通知导致第二列冻结的问题；天气/BMW 仍每 30 秒刷新 |
| 5 行歌词 + 底部单行元信息 | v10.12 | 歌词由 3 行扩为 5 行（当前行白粗 AF32，后续 4 行逐级变小变灰）；底部单行底边 `AY(362)` 与第三列日期/农历底边严格对齐 |
| 底部重排 | v10.13 | 从左到右依次为**无底色播放按钮** →「歌曲名 `-` 作者」→ **44px 圆形专辑图置底** |
| 只用真实歌词行 | v10.14 | 删除把已唱历史行下移充当"后续歌词"的滚动缓存（那是第二行错位的根因）；MediaRemote 无"后续歌词"字段，未拿到真实后续行时绝不伪造 |
| **在线 LRC 真实 5 行** | **v10.15** | 按歌名/歌手/时长评分匹配网易云公开搜索与歌词接口，解析 `[mm:ss.xxx]` 并过滤作词/作曲等元信息；按播放进度返回当前行 + 后续 4 行真实歌词，static 缓存、零 ivar |
| **当前行锚定消除慢半拍** | **v10.16** | 以音乐 App 实时推送在 `kMRMediaRemoteNowPlayingInfoTitle` 中的当前演唱行为锚点匹配 LRC（精确 / ≥4 字包含、副歌取最接近时间行），解决 `ElapsedTime` 与 1 秒轮询滞后；未命中时回退「已播秒数 + 0.8s 前瞻」 |
| **手动双态 + 专辑态跑位修复** | **v10.18** | 删除有副作用的自动判定，保留第二列上下滑切换歌词态/专辑态，**默认歌词态**；`layoutMusicWidget` 每次完整重置第二列全部子视图，两态绝不混搭；专辑态当前歌词固定在 `AY(318)`（时间下方、歌手上方），不再跑到顶部被大圆封面遮挡 |
| **待机文案** | **v10.20 / v10.23** | 未启动音频应用（MediaRemote 返回 NULL）时：顶部第 1 行显示「**尊贵的宝马车主**」，底部行中间显示「**轻点一下，音乐马上就来**」 |

### 2.3 音频自动拉起与上车自动播放

| 功能 | 版本 | 说明 |
|---|---|---|
| **无音频时点击第二列起播** | **v10.21** | 点击第二列先查 `MRMediaRemoteGetNowPlayingInfo`：有曲目 → 原 `TogglePlayPause`；无曲目 → `dlopen` 私有 `SpringBoardServices` 调 `SBSLaunchApplicationWithIdentifier` 启动音频 App，随后从 1.2s 起每 0.5s 补发 `MRMediaRemoteCommandPlay`，检测到 `NowPlayingApplicationIsPlaying` 即停（最长 6s，防重入）；被 SpringBoard 拒绝时兜底发系统 Play |
| **默认启动 App** | **v10.22** | 默认 Bundle ID 设为 `com.yeelion.kwplayersimple`，可用 `auto_play_app.txt` 覆盖，无需重装 deb |
| **上车自动播放（免点击）** | **v10.24** | `axs_autoTryPlayOnIdle()` 在 widget 创建后 2s 触发，并复用 1s 定时器每 5s 兜底；无曲目时自动拉起并播放。单次进程最多 4 次尝试；**一旦本进程出现过曲目即置 `everHadTrack=YES`，永久停止自动干预**，用户手动暂停不会被重新拉起 |

以上新增逻辑全部采用**纯 C 静态函数 / 文件级 static 状态 / 局部 block**，**零新增 ivar、零新增 ObjC 方法**，ObjC 元数据与稳定基线保持一致（详见第 5 节）。

---

## 3. 交互手势

| 手势 | 区域 | 行为 |
|---|---|---|
| 单击 | 第一列车图 | 切换下一张车图（左出右进动画，并持久化） |
| 单击 | 第二列 | 有曲目 → 播放/暂停；无曲目 → 拉起音频 App 并播放 |
| 上滑 / 下滑 | 第二列 | 切换**歌词态 / 专辑态**（默认歌词态） |
| 上滑 / 下滑 | 第一列或第三列 | 切换上一张 / 下一张车图（并持久化） |
| 左滑 / 右滑 | 第二列 | 上一曲 / 下一曲 |

---

## 4. 配置文件与数据路径

所有用户数据位于 `/var/jb/var/mobile/Library/SUMusicWidget/`（rootless），组件与设置面板共享，不上传网络。

| 路径 | 用途 | 示例 / 说明 |
|---|---|---|
| `Images/` | 自定义车图目录 | 放 `png/jpg/jpeg/heic`，按自然文件名排序；也可在「设置 → SUMusicWidget → 从相册添加图片」 |
| `selected_car.txt` | 记住上次选中的车图 | `__default__` 表示内置 `bmw.png`；其它为 `Images/` 中的文件名。删除即恢复默认图 |
| `auto_play_app.txt` | 覆盖自动拉起的音频 App | 单行 Bundle ID，如 `com.yeelion.kwplayersimple`；默认即此值 |
| `auto_play_on_connect.txt` | 上车自动播放总开关 | 写 `0` / `false` / `NO` 关闭，默认开启 |
| `airaw_bridge.json` | BMW 车辆数据快照 | 由 Scriptable 桥接脚本写入；原生组件同时扫描各 App 容器下 `Documents/LSP/airaw_bridge.json` |
| `/var/jb/Library/Airaw/Preferences/com.sugiuta.sumusicwidget.plist` | 天气与配色偏好 | `wxCity` / `wxCityInput` / `wxAutoLoc` / `wxTemp` / `wxCode` / `kColorType` 等 |

**待机态表现**：当 `MRMediaRemoteGetNowPlayingInfo` 返回 NULL 时，`axs_applyNowPlayingInfo:` 不执行，保留初始文案「尊贵的宝马车主」+「轻点一下，音乐马上就来」，播放按钮为透明播放三角、封面为空圆；若 MediaRemote 仍缓存上一条播放信息，则会继续显示上次歌曲（组件不主动清空）。

---

## 5. 零 ivar 契约（贡献者必读）

本项目在安装/点击时曾反复触发 Airaw 闪退。经多轮定位，稳定性基线要求 **`SUMusicWidget` 类实例布局不得改变**：

- `__objc_ivar = 0x160`
- `__objc_const = 0x2160`
- `__objc_data = 0x280`
- `__objc_classlist = 0x40`

因此**不要在 `@implementation SUMusicWidget { ... }` 中新增任何 ivar 或 property，也不要新增 ObjC 方法**：新状态一律用文件级 `static` 变量、关联对象或外部文本文件；新逻辑写成纯 C `static` 函数。原生二进制须为 `arm64 + arm64e` 双架构、adhoc 签名。每次构建后运行：

```sh
python3 verify_ivars.py .build/SUMusicWidget.arm64
```

并确认上述 4 个 section 尺寸与基线一致。设置页 `Config.plist` 保持标准单元格（1320 B），**不要添加自定义 `cellClass` 或 PreferenceLoader 注册**——两者都曾导致配置页空白或闪退。

---

## 6. 构建、校验与安装

### 6.1 macOS 本机编译（推荐，arm64 + arm64e）

需要 Xcode 及 `iPhoneOS16.2.sdk`：

```sh
sh compile-native.sh          # 产出 .build/SUMusicWidget 与 .build/SUMusicWidgetPrefs（双架构 + adhoc）
python3 verify_ivars.py .build/SUMusicWidget.arm64
python3 package-deb.py        # 产出 packages/com.sugiuta.sumusicwidget_<VER>_iphoneos-arm64.deb
```

`package-deb.py` 中的 `VER` 为版本号；`data.tar.lzma` 必须使用 **`lzma.FORMAT_ALONE`**（魔数 `5d0000`），不能用 XZ 格式，否则 dpkg 解压报 `lzma error`。

### 6.2 GitHub Actions / Linux 交叉编译

推送到 `main` / `master` 会触发 `.github/workflows/build.yml`（Ubuntu 上用 `build-linux.sh rootless` 交叉编译，仅 arm64 单切片）：

```sh
AXS_ARCHS=arm64 \
AXS_INSTALL_NAME="/var/jb/Library/Airaw/Widgets/Controls/SUMusicWidget.bundle/SUMusicWidget" \
  sh build-linux.sh rootless
```

### 6.3 deb 安装内容

| 目标 | 路径 |
|---|---|
| Airaw 组件 | `/var/jb/Library/Airaw/Widgets/Controls/SUMusicWidget.bundle/`（含 `SUMusicWidget`、`Info.plist`、`AirawInfo.plist`、`Config.plist`、`bmw.png`） |
| 设置面板 | `/var/jb/Library/PreferenceBundles/SUMusicWidgetPrefs.bundle/`（基础相册管理，无 PreferenceLoader 注册） |

用 TrollStore / Sileo / Filza 安装 deb 后，打开 **Airaw → 小部件 → 添加**，选择 SUMusicWidget；若已添加旧版，先删除再重新添加以套用新布局。bundle 名/类名/包名故意与原版一致（`SUMusicWidget` / `com.sugiuta.sumusicwidget`），安装本 deb 属于对原版的升级覆盖。

---

## 7. 浏览器预览

打开 [Preview/ThreeColumn-Preview.html](Preview/ThreeColumn-Preview.html) 可在电脑上交互验证：

- 点击第一列车图：30 张车图双缓冲左出右进动画，选择写入 `localStorage` 刷新保留（对应 v10.19 持久化）
- 在第二列上下滚轮/滑动：切换歌词态 / 专辑态（对应 v10.18）
- 「▶ 模拟音乐播放」/「模拟无音频播放」：切换待机文案与歌词演示（对应 v10.20 / v10.23）
- 「🚗 模拟上车自动播放」：模拟 v10.24 自动起播提示并进入歌词演示

> 硬性约定：**每次更新 deb 包必须同步更新 `Preview/ThreeColumn-Preview.html`**，保证预览与实际包内容一致。

---

## 8. 近期版本历史

| 版本 | 变更摘要 |
|---|---|
| v10.8 | 车图点击左出右进动画；预览接入 30 张车图与双缓冲丝滑过渡 |
| v10.9 | 设置页预览音乐 1 秒主动轮询实时刷新 |
| v10.10 ~ v10.11 | 纯音乐提示切专辑态、歌词分层判定（v10.12 后由手动双态替代） |
| v10.12 | 歌词 3→5 行；底部单行元信息与右侧日期底边对齐 |
| v10.13 | 底部重排：无底色播放按钮 - 歌曲名 - 作者 - 置底专辑图 |
| v10.14 | 删除伪造历史行，只用真实推送歌词，修复第二行错位 |
| v10.15 | 接入网易云在线 LRC，按进度显示 5 行真实后续歌词 |
| v10.16 | 以 App 当前歌词行锚定 LRC，消除高亮慢半拍 |
| v10.17 | 曾短暂删除双态判断、默认永久歌词态（v10.18 已恢复手动切换） |
| v10.18 | 恢复第二列上下滑双态（默认歌词态），修复专辑态歌词跑上方被遮挡 |
| v10.19 | 车图选择持久化，下次上车保留上次选中的图片 |
| v10.20 | 无音频待机文案：「尊贵的宝马车主」+「天道酬勤 开心就好」（后者于 v10.23 更新） |
| v10.21 | 无音频时点击第二列拉起音频 App 并自动发 Play |
| v10.22 | 默认启动音频 App 设为 `com.yeelion.kwplayersimple` |
| v10.23 | 待机底部文案改为「轻点一下，音乐马上就来」 |
| **v10.24** | **上车自动播放音乐（无需点击），带次数上限、防打扰开关** |

---

## 9. 已知限制

1. **Scriptable 桥接时效**：车辆数据刷新频率受 iOS WidgetKit 限制，实时门窗状态存在延迟；无桥接文件时第一列只显示车图。
2. **在线 LRC 依赖**：歌词依赖网易云公开搜索/歌词接口与网络连通性；未命中、无网络或纯音乐时回退为仅显示 App 推送的真实歌词行（不伪造）。
3. **自动起播的系统限制**：`SBSLaunchApplicationWithIdentifier` 由非 SpringBoard 进程调用，在 iOS 16.2 下可能受 entitlement 限制；若被拒绝，代码兜底发系统 Play 命令唤醒上次播放的 App，冷启动后首次拉起可能需要真机确认。若不需要自动播放，写 `0` 到 `auto_play_on_connect.txt` 关闭。
4. **私有 API**：使用 MediaRemote、SpringBoardServices 等私有框架，仅适用于已越狱设备，无法上架 App Store，系统大版本升级后需重新验证。
5. **素材授权**：车辆图片与第三方 Scriptable 脚本请按各自许可使用，本项目 MIT 许可不覆盖第三方素材版权。

---

## 10. 目录结构

```text
SUMusicWidget-BMW/
├── Widget/
│   ├── SUMusicWidget.m          # 主组件：三列布局、手势、LRC、自动起播
│   └── Classes/                 # 进度环、滚动标签等辅助类
├── Shared/
│   ├── SUBMWBridge.m/.h         # BMW 车辆桥接 JSON 发现与读取
│   ├── SUImageStore.m/.h        # Images/ 目录自然排序读写
│   └── SUWeather.m/.h           # Open-Meteo 天气与偏好
├── Prefs/                       # 设置面板（相册管理）
├── Resources/                   # Info.plist / AirawInfo.plist / Config.plist / bmw.png
├── Assets/                      # 改造版 bmw-linker-airaw.scriptable
├── Preview/
│   ├── ThreeColumn-Preview.html # v10.24 交互式浏览器预览（无外部依赖）
│   └── cars30/                  # 30 张 900×382 车图
├── packages/                    # 各版本 deb 构建产物
├── compile-native.sh            # macOS 双架构编译
├── package-deb.py               # 纯 Python rootless deb 打包
├── verify_ivars.py              # 零 ivar 契约校验
└── build-linux.sh               # Linux 交叉编译（CI 使用）
```

---

## 11. 许可与致谢

- 原始项目：[Dcsyhi1998/SUMusicWidget](https://github.com/Dcsyhi1998/SUMusicWidget)，MIT License（见 [LICENSE](LICENSE)）。
- 车辆数据桥接思路来自 bmw-linker 社区脚本改造；天气数据来自 [Open-Meteo](https://open-meteo.com/)；在线歌词来自网易云音乐公开接口（仅供个人设备使用）。
- 本项目延续 MIT 许可发布；第三方脚本、图像与商标权利归各自权利人所有。
