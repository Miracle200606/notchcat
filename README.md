# NotchCat

轻量原生 macOS 刘海像素猫伴侣（纯 AppKit + CoreAnimation + 纯 C Unix Socket 转发器，零 Electron / 零第三方框架），专为带刘海的 Apple Silicon MacBook 打造，融合 **Google Antigravity & ChatGPT / Codex 双 AI 助手状态监测**、**额度 / 轮次 HUD** 与 **Apple Music 灵动岛微控**。

## 核心特性（v1.3.3）

- **纯黑 `#000000` 刘海一体化 + 暗黑像素风展开卡片**
  - 紧贴 MacBook 硬件刘海左侧无缝衔接（零接缝凹口），采用连续曲率三次贝塞尔凹耳与圆角。
  - **两段式正交展开 / 收回**：展开时先水平伸出再垂直落开，收回时先垂直收平至刘海底线再水平缩回待机位；过渡期间自适应切至 **120 Hz ProMotion**，静止后回落 **30 Hz**。
  - 展开卡片采用纯中性碳黑单色像素风（零蓝紫偏色、零盒套盒冗余），底部「打开 Antigravity / 打开 ChatGPT」全宽纯白 3D 像素键帽采用与外层刘海同心的阶梯像素圆角，按下带真实物理下沉与弹性回弹。
- **双 AI 助手联动（Antigravity + ChatGPT / Codex）与额度 HUD**
  - **零配置接入 ChatGPT / Codex**：内置 `CodexRolloutWatcher` 自动监听 `~/.codex/sessions/**/rollout-*.jsonl`，无需重启或手动批准 Hook 即可实时同步思考、执行与完成状态（亦支持 `install-hooks.sh` 写入标准 Hook）。
  - **智能优先级切换**：右键菜单支持在「自动优先工作中 / Antigravity / ChatGPT(Codex)」间随时手动切换；双端同时打开时优先响应手动锁定项，未锁定时自动跟随正在工作的 Agent。
  - **右上角无框极简 HUD & 真实订阅额度**：实时展示状态胶囊（`休息中` / 暖金色 `思考中` / `干活中` / `已完成` / `异常`）、当前轮次计时、精简活动提示与像素能量条——**Antigravity** 通过官方 `agy usage --json` 接入真实订阅 `5h / 7d` 剩余额度（未安装 CLI 或离线时自动回落为本地持久化每日轮次与累计时长 `今日 N轮 Xm`）；**Codex** 支持官方 `5h / 7d` 剩余额度并在第三方/自定义 Provider 下自动回落为实时上下文窗口剩余百分比（`CTX XX%`）。
  - **悬停明细浮窗 & 周期切换**：自研无焦点暗黑像素浮窗（解决后台非激活面板下原生 tooltip 不显示的问题），悬停额度条可查看各模型组余量、重置倒计时与今日统计；右键菜单「额度周期」支持一键切换并持久化记忆 **5 小时额度 / 7 天额度**。
  - **防流量与隐私泄露**：后台调用 `agy` / `codex` CLI 时自动透传 macOS 系统代理（SOCKS5 强制 `socks5h://` 防 DNS 泄漏）、隔离工作目录至临时目录、严格绑定「自动检测更新」联网总闸，零后台轮询、零敏感落盘。
- **5 种手工像素猫咪 + AI 像素发卡 + 省电闭眼打盹**
  - 右键菜单随时切换并记忆 5 种原创像素猫：**三花奶猫**、**大橘猫**、**奶牛猫**、**暹罗猫**、**英短蓝猫**。
  - 唯一 `heroCat` 整数像素骨架（`96×84`），100% 零抗锯齿纯像素宝石大眼平滑追随鼠标；展开后在左额角佩戴无外框高精像素 AI 图标发卡（Antigravity 四色内凹 Gemini 星芒 / ChatGPT 15×15 白底黑瓣六瓣花结）。
  - **空闲省电打盹**：收起待机时鼠标静止 6 秒后小猫缓慢合眼（`︶ ︶`）并自动切至 **1 Hz 低功耗休眠**，鼠标一动即刻无感唤醒。
  - **摸猫互动**：展开后点击小猫触发 120 Hz GPU 压扁回弹（Squash & Stretch）、`^ ^` 笑眼泛红、极速摇尾与连击爱心/金色星光。
- **星露谷风像素右键菜单**
  - 独立木框羊皮纸像素对话框，支持从鼠标右键光标位置锚点弹性弹出与收回、60 fps 丝滑悬停光带与 RPG `▸` 光标律动、二级子菜单防误触斜角延迟、内置拖拽像素音量条与「退出」入口。
- **Apple Music 灵动岛微控与摇头律动**
  - 通过 `DistributedNotificationCenter`（`com.apple.Music.playerInfo`）零轮询实时同步曲名、歌手与专辑封面（未启动 Apple Music 时绝不自动拉起）。
  - 播放音乐时小猫随节拍摇头晃脑并飘出像素音符 `♪`；控制栏内置一体化封面像素按键（9×9 斜梁双八分音符 `♫` 居中图标）与视觉质心校准的 `◀◀ / ▶ / ❚❚ / ▶▶` 像素键帽。
- **原创轻巧音效系统（防吞音 / 外接 DAC 保活）**
  - 内置 7 个原创 48 kHz 立体声 WAV 音效（由 [scripts/generate-sounds.py](scripts/generate-sounds.py) 纯代码生成，MIT 开源零版权依赖），内置前导静音填充与外接 USB/蓝牙 DAC 智能保活，消除首音被吞问题；收起态静默不打扰。
- **自动检测与一键安全更新（可一键关闭后台联网）**
  - 默认每 `24 h` 静默检测 GitHub Release 签名清单 `update-v1.json`；发现新版本后在展开卡片顶部与右键菜单温和提示。
  - 点击「一键更新」自动完成流式下载、`CryptoKit` Ed25519 + SHA-256 双重验签、预检、APFS 原子替换与重启（异常自动回滚旧版），完整保留小猫品种、音效音量、更新开关与默认 `/Applications/NotchCat.app` 下的 Hooks。
  - 右键菜单「更新 → 自动检测更新」可随时关闭，关闭后恢复零后台联网状态。

## 构建与安装

需要 macOS 15.0+（Apple Silicon / `arm64`）与 Xcode Command Line Tools（`swiftc` / `clang`）。

```sh
chmod +x scripts/*.sh
./scripts/build.sh --install
open -a /Applications/NotchCat.app
```

> 首次在展开卡片中点击 Apple Music 播放控制按钮时，macOS 会弹出一次「允许 NotchCat 控制音乐」自动化权限提示，点允许即可。由于开源构建采用本地 ad-hoc 签名，覆盖升级到新版本后如 macOS 15+ 使旧版自动化授权失效，在「系统设置 → 隐私与安全性 → 自动化」中重新勾选 NotchCat 即可。

## 接入 / 卸载 Hooks

```sh
# 写入 Antigravity (~/.gemini/config/hooks.json) 与可选 Codex Hooks（保留已有配置，首次自动备份）
./scripts/install-hooks.sh

# 仅移除 notchcat 相关 Hook 条目，并可选清理 socket / lock
./scripts/uninstall-hooks.sh --clean-socket
```

- **Antigravity**：运行 `install-hooks.sh` 后新开会话（或重启一次 Antigravity）即可实时联动；仅监听 `PreInvocation`、`PostToolUse`、`PostInvocation`、`Stop`，绝不拦截工具审批。
- **ChatGPT / Codex**：安装即自动通过本地会话流监听生效，无需额外配置；仅读取本地私有会话事件，无遥测、不上传会话内容。

## 版本迭代日志

### v1.3.3
- **Antigravity 真实订阅额度接入**：新增官方 `agy usage --json` 解析与节流拉取（启动 / 展开卡片 ≥5 分钟 / 对话完成 ≥60 秒），直接展示 Gemini 真实剩余百分比与重置倒计时；未装 CLI 或离线时自动无缝回落至 `今日 N轮 Xm`。
- **防流量与隐私泄露加固**：通过 `CFNetworkCopySystemProxySettings` 自动向 CLI 子进程透传 macOS 系统代理（SOCKS5 强制 `socks5h://` 防止 DNS 泄漏）及 `NO_PROXY`；将额度查询联网总闸绑定至右键菜单「自动检测更新」开关；子进程工作目录隔离至 `NSTemporaryDirectory()`，硬超时 10 秒清理，零残留进程与零敏感落盘。
- **自研暗黑像素悬停浮窗**：新增 `PixelQuotaTooltipPanel`，解决 `.nonactivatingPanel` 非激活浮窗下 macOS 原生 `toolTip` 被屏蔽的问题，悬停额度条 `0.16s` 渐显 Gemini / Claude & GPT 双组 `5h/7d` 余量、重置时间与今日统计明细。
- **5 小时 / 7 天额度周期切换**：右键菜单新增「额度周期」分组，实时显示双窗口余量并一键切换，同时对 Antigravity 与 Codex 生效并持久化记忆。

### v1.3.2
- **卡片暗黑像素风统一**：展开卡片重构为纯中性碳黑单色像素体系（与纯黑刘海浑然一体），移除卡片内「退出」按钮并统一收归右键菜单，底部「打开 Antigravity / 打开 ChatGPT」改为单行全宽同心阶梯圆角白色 3D 像素键帽。
- **额度 / 轮次 HUD 与暖金思考态**：右上角新增无框极简像素能量条（Codex 显示官方 `5h/7d` 额度或 `CTX %` 上下文余量，Antigravity 显示本地持久化每日轮次与时长）；`思考中` 状态徽标、文案与小猫 `?` 道具统一改为暖金色。
- **小猫像素 AI 发卡与省电打盹**：去掉文字 `AGY` 标签，改为小猫左额角无外框像素发卡（四色内凹 Gemini 星芒 / 15×15 白底黑瓣 OpenAI 花结）；收起待机静止 6 秒自动闭眼（`︶ ︶`）进入 1 Hz 低功耗休眠，鼠标移动即时唤醒。
- **Apple Music 细节精修与动效升级**：重绘 9×9 标准斜梁双八分音符 `♫` 并将封面格合并为整体按压像素按键（消除悬停边框分离）；修复 `NSButton.isFlipped` 导致图标倒置与 3D 键帽底边错位；引入 0.5pt Retina 舍入与 `+1.5pt` 视觉质心补偿让播放三角 `▶` 光学居中；优化按钮弹性按压与右键菜单 60 fps 悬停光带/子菜单防误触动效。

### v1.3.1
- **双 AI 助手支持与零配置 Codex 监听**：新增 `CodexRolloutWatcher` 递归扫描并按时间线归并 `~/.codex/sessions/**/rollout-*.jsonl`，支持 ChatGPT / Codex 零配置联动，右键菜单支持手动锁定或自动优先工作中的 Agent。
- **右键菜单光标锚点动效**：菜单改为从鼠标右键点击位置锚点弹性弹出与收回，并修复点击展开卡片时不关闭右键菜单的问题。
- **代码审计加固**：修复 Hook 与 Rollout 状态对账、跨日会话扫描与运行态应用路径优先匹配等问题。

### v1.3.0
- **星露谷风像素右键菜单**：全新手绘木框羊皮纸像素对话框菜单，内置自定义像素图标、像素分隔饰条、二级品种子菜单与可拖拽像素音量条。

### v1.2.2 / v1.2.1
- **音频防吞音彻底修复**：新增 40 ms 前导静音填充与智能外接 USB / 蓝牙 DAC 保活机制，彻底解决音频起音被吞截断的问题。
- **安全加固**：强化更新器软链/目录校验、Socket `O_CLOEXEC` 隔离与发布脚本验签自检。

### v1.2.0
- **全自动 Ed25519 签名更新器**：新增 `UpdateManager`、`UpdateBannerView`、APFS 原子替换与异常回滚机制、`scripts/release.sh` 自动化发版签名流水线，以及 97 项核心单元测试；右键菜单支持一键关闭后台更新检测。
- **工具状态文案精修**：工具执行状态行升级为友好中文双色提示与过期态自动清理。

### v1.1.1 / v1.1.0
- **5 款像素猫咪与 100% 纯像素大眼**：新增 5 种原创猫咪品种切换与持久化记忆，升级 8×8 零抗锯齿纯像素宝石大眼与逐行眨眼，加入 120 Hz GPU 摸猫压扁回弹与多爱心/星光连击特效，内置 Fusion Pixel 12px 像素字体。

## 开源协议

本项目代码基于 [MIT License](LICENSE) 开源；内置字体 [Fusion Pixel Font](Resources/fonts/OFL-fusion-pixel.txt) 遵循 SIL Open Font License 1.1。
