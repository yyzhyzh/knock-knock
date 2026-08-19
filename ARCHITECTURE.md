# Knock-Knock 架构

两个 app，一层共享核心。**手表是钟的本体**（调度与触达都在表上）；**iPhone 是薄伴侣**（只做编辑和推送）。

## 模块地图

| 位置 | 文件 | 职责 |
|---|---|---|
| Shared | `Model.swift` | `Question` / `Settings` 两个值类型；默认三题（固定 UUID） |
| Shared | `Store.swift` | 唯一持久层：UserDefaults + JSON；同步 payload 的编解码 |
| Shared | `Scheduler.swift` | 纯函数调度：未来 14 天，每活跃日 ≤N 个随机时刻，构造式保证间隔 ≥90 分钟，墙上时间抗 DST |
| Shared | `Notifier.swift` | 本地通知：单一 category（`knock`）+ 全量重排（仅手表端调用，走串行队列） |
| Watch | `KnockWatchApp.swift` | 入口 + AppDelegate：通知授权、前台展示；注册通知场景 |
| Watch | `NotificationController.swift` | 敲击的长看界面：黑屏一问 + 抬腕「叩、叩」触感，整屏无按钮 |
| Watch | `ContentView.swift` | 一屏一问，点一下换一题；同步/回前台自动刷新 |
| Watch | `WatchSession.swift` | 接收同步 → 落库 → 重排 → 广播刷新；回传授权与真实 pending 状态 |
| iOS | `KnockApp.swift` | 入口 + `Model`（编辑态唯一数据源，didSet 即持久化并推送） |
| iOS | `RootView.swift` | 按当前皮分发 + 风格面板。编辑无导航；关于页是全屏说明浮层 |
| iOS | `Style.swift` | 两套皮的枚举、配色、字体，以及标题 / 空态 / 共用操作 / 关于文案（`InterfaceCopy`） |
| iOS | `Editing.swift` | 两套皮共用的编辑动作与输入规则：增删、UUID 安全绑定、空草稿回收、输入清洗、原生完成键与点空白收键盘 |
| iOS | `TerminalViews.swift` / `Win98Views.swift` | 两套皮各自的主屏与关于页。题目就地改；关于共用事实、各穿各的壳 |
| iOS | `PhoneSession.swift` | 1 秒防抖推送题库；接收并发布手表诊断快照 |

## 数据流（从编辑到敲击）

```
iPhone 就地编辑题目
  → Model.didSet → Store 落库 → PhoneSession.push()（1s 防抖）
  → WCSession.updateApplicationContext（语义=最新状态，离线自动补送）
  → 手表 WatchSession.apply → 手表 Store 落库
  → Notifier.reschedule()：
      注册单一 category（knock，无 action）
      → Scheduler.plan() 生成随机时刻 × 随机抽题
      → 排入本地通知（title=叩、叩。 body=题目 userInfo=题目 id，≤60 条）
  → 敲击触达（到达的声与震是系统统一的）
  → 抬腕长看 = NotificationController：黑屏一问 + 「叩、叩」双击触感——
      整屏只有这句话，没有任何按钮（回应功能已移除，看见即完成）

手表每次授权/重排完成
  → 查询 UNUserNotificationCenter 的授权、pending 数量与下一次时间
  → WCSession.updateApplicationContext 回传只读诊断快照
  → iPhone 任一皮肤「关于」页显示授权 / 配置同步 / 排程断点（不提供试敲）
```


## 关键决策与理由

- **手表是调度的唯一源头**：iPhone 不排通知，避免双端重复敲。用户不戴表就收不到——watch-first 的有意取舍。
- **同步走 WatchConnectivity，不走 iCloud**：免费开发者账号（Personal Team）没有 iCloud entitlement；App Groups 不跨设备。`updateApplicationContext` 的"最新状态覆盖"语义正好匹配题库同步，不需要消息队列。payload 仍带固定节奏只为兼容旧手表，新版手表忽略收到的 settings 并使用内置值。
- **默认三题固定 UUID**：双端各自首启时生成的默认题 id 一致，通知 userInfo 里的题目身份因此稳定。
- **预排 14 天、上限 60 条、只截整天**：系统 pending 上限 64。固定 3 次/天时最多 42 条，完整覆盖 14 天；通用裁剪逻辑仍保证任何节奏都不留下半天计划。手表 app 每次进前台滚动补充；缓冲耗尽才会断供（未来可加后台刷新任务兜底）。`plannedTimes` 只记录 add 成功的请求——授权被拒不产生"幻影历史"；已触发历史按 24 小时窗口保留，跨午夜仍守住间隔。
- **调度用构造式采样而非拒绝采样**：在 `[0, window-(n-1)·gap]` 取 n 个均匀随机偏移排序后加 `i·gap`，数学上等价于"均匀随机且保证间隔"，永不违反 90 分钟约束；窗口塞不下时自动降低当日次数（间隔是宪法硬约束，次数不是）。时刻用日历墙上时间构造，跨 DST 仍落在用户配置的窗口内。
- **计划是确定性的（按日种子）**：每天的时刻由"日期 + 全部调度设置"经 SplitMix64 生成，同参数永远同结果。因此 reschedule 幂等——反复进前台/收同步只是复现同一计划，过去的被滤掉、未来的不变，**今天绝不会多敲**。选题同理按时刻种子。注意种子不能用 `Hashable.hashValue`（Swift Hasher 每次启动随机化）。
- **全局时间序的间隔过滤 + 回看一天**：生成从昨天（offset -1）开始，所有时刻排序后走一遍，与前一保留时刻间隔 <90 分钟的直接丢弃。跨日相邻（近全天窗口）、DST 顺延压缩、午夜后重排三类边界一并兜住；回看一天在数学上足够（跨日最多丢边界第一个候选，判定只依赖前一天最后保留时刻），宁可少敲一次。
- **`reschedule()` 在专用串行队列执行**：scenePhase、授权回调、WCSession delegate 三个入口可能并发触发，不串行会产生"两边都先清空再各排一批"的重复计划。
- **触发器钉死绝对时刻 + 时区变更立即重排**：DateComponents 带排程时的 timeZone，跨时区后不随新时区墙上时钟漂移（与 `plannedTimes` 的绝对时刻账本保持一致）；同时监听 `NSSystemTimeZoneDidChange` 触发重排，新时区的活跃窗口即刻生效。
- **通知 identifier 按计划时刻稳定生成（`knock-<unix秒>`）**：串行队列只保证"发起"有序，通知中心那头是异步的；稳定 id 让同 id 的 add 成为替换语义，配合 diff 式更新（只删过期 id），重复请求从构造上不可能。重排用信号量 + DispatchGroup 等待**全部 add 的 completion 落地**后才放行下一轮——否则下一轮 getPending 看不见在途请求，会留下新旧两套计划。
- **iPhone 端实现 `sessionWatchStateDidChange` 重发**：覆盖"先在 iPhone 配置、后装手表 app"的场景，否则 `updateApplicationContext` 因 watchAppNotInstalled 静默失败。
- **真机诊断走手表 → iPhone 的反向 applicationContext**：通知是手表本机系统状态，iPhone 无法直接查询。手表在授权与每次重排完成后回传授权状态、配置稳定指纹、真实 pending 数量、下一次时间和 add 错误；异步查询用代次丢弃乱序旧结果。iPhone 两套皮的关于页只读展示同一份状态，状态 15 分钟过期，卸载/换表立即清空；不加试敲按钮、不改变调度。双向 applicationContext 各有独立的发送槽，不会互相覆盖。
- **关于页是全屏可滚动说明层，不是编辑导航**：旧 Win98 关于框固定 220pt，当前三行勉强能放，加入产品介绍必然截断。两套皮现在各有明确入口、各自渲染全屏浮层，产品介绍 / 版本 / 手表诊断统一取 `InterfaceCopy.About` 与同一 `PhoneSession`；Win98 删除重复主屏功能的「文件 / 编辑」菜单，只保留「帮助」。
- **本地化资源双端共用，用户内容不翻译**：`Sources/Shared/Resources` 的英文与简体中文 `Localizable.strings` 同时进入 iOS / watchOS bundle，`L10n` 是唯一字符串入口；开发语言设为英文，所以未支持语言回退英文。默认三题在尚无持久数据时按系统语言生成，固定 UUID 不变；一旦进入题库，它就是用户内容，切换系统语言也不改写。
- **通知的品牌体感全部做在抬腕之后**：到达一瞬的声音与触感被 watchOS 焊死（自定义通知声音不支持，Apple 官方确认；触感波形同理），能自定义的只有短看标题、长看界面、以及长看亮起时 app 主动播的触感。标题「叩、叩。」是拟声词——敲击声本身，不是 app 开口（不违"无人格"红线），同时让通知中心里每条 Knock-Knock 一眼可辨；长看黑屏一问与主屏同构，亮起时补两记 `.start` 触感（0.22s 间隔）作为 Knock-Knock 的节奏签名。
- **不做试敲按钮**（2026-07-22 移除）：曾迭代三版（iPhone 本地通知转发→sendMessage→transferUserInfo），最终判定为开发期脚手架而非产品功能——用户视角"通知就是产品本身"。真机验收从任一皮肤的关于页读取下一次真实计划后等待；整条测试链路（按钮、WC 测试通道、fireTestKnock、testID 特判）已删。
- **单一 category（`knock`）+ userInfo 携带题目身份**：自定义长看界面 `WKNotificationScene(controller:category:)` 的 category 是编译期常量。通知不带任何 action——回应功能已于 v1 移除，长看整屏只有问题本身；文本按 userInfo 读**当前**题库（改措辞即生效，删题退回排程快照）。
- **题库编辑上限按 UTF-8 字节算（50 题 × 180B）**：字符数挡不住 emoji（一个家庭 emoji 是 1 字素 ~25 字节），字节上限才能把 applicationContext payload 钉死在 WCSession 限制（~64KB）之下，`payloadTooLarge` 从源头不可能发生；截断用 `clipped(toUTF8Bytes:)`，永不切开字素簇。其余瞬时同步失败单次重试，且下次任何编辑/激活/装表都会自动重发。
- **就地编辑用 UUID 安全绑定**：不能把数组下标绑定直接交给输入框。换皮、删当前题或回收空草稿时，旧输入框会在行删除后才结束编辑，再读失效下标会越界崩溃。两套皮统一经 `Model.textBinding(for:)` 按 id 查找；题已删除时迟到读写安全退场。
- **题目输入包一层 `UITextView`，不画自制完成栏**：SwiftUI 多行 `TextField` 到 `onChange` 时，选区已经可能被回车替换，无法再安全判断回车与粘贴。`QuestionEditor` 在编辑事件发生前拦截单独回车，保留选区并收键盘；多行粘贴仍经过统一清洗。点输入框外或拖动列表也会结束编辑，输入本身实时保存。
- **终端列表用 `.plain` 样式**：去掉系统 grouped 行底，黑色壳才能完整铺满；Windows 98 用自己的 ScrollView 列表框。
- **持久化用 UserDefaults + JSON，不用 SwiftData/CoreData**：数据量是几十条题 + 一份计划，一个 enum 静态层足够，少一个依赖少一类 bug。
- **SWIFT_VERSION 固定 5.0**：单例 + 系统框架 delegate 回调的写法在 Swift 6 严格并发下会大量报错，v1 不值得为此重构。

## 已知边界（有意为之，别当 bug 修）

- 不戴表 / 手表 app 两周不进前台 → 收不到敲击
- 节奏固定为每天 3 次、09:00–22:00、七天全敲；旧版本保存过的自定义值会在双端启动时归位
- 通知**到达一瞬**的声音与触感是系统默认，watchOS 第三方 app 改不了（声音、触感波形都不行）；Knock-Knock 的差异化在抬腕后的长看。长看 `WKInterfaceDevice.play()` 的实际触感效果文档只保证前台生效，真机验证项见 RELEASE.md 冒烟清单
- 长看里能铺纯黑的只有内容卡片（我们的视图）；顶部 sash 与底部"关闭"按钮是系统强制 chrome，无 API 可去（`sashColor` / `wantsSashBlur` 覆写在当前 watchOS 也无效，26.2 模拟器实证）——缓解：文字块高 = 屏高 57%（含系统内边距校准）让问题落在可视区光学中心 + 尾部垫块把"关闭"推到折叠线下，抬腕第一眼整屏只有问题；放腕即自动关闭
- 固定活跃窗口不跨午夜；通用 Scheduler 在窗口塞不下 N×90 分钟时宁可降次也不破坏间隔
- DST 跳时若窗口覆盖被跳过的凌晨时段，该时刻由系统顺延到下一个有效时间
