# NotchCat

轻量原生 macOS 刘海像素猫伴侣（纯 AppKit + CoreAnimation + 纯 C Unix Socket 转发器），专为带刘海的 MacBook 打造，融合 **Google Antigravity 会话状态监测** 与 **Apple Music 灵动岛微控**。

## 特性（v1.1.1）

- **纯黑 `#000000` 刘海一体化外形**
  - 紧贴 MacBook 硬件刘海左侧无缝衔接（零接缝凹口），采用苹果连续曲率风格的三次贝塞尔凹耳与圆角。
  - **两段式正交展开 / 收回**：展开时先水平伸出再垂直落开，收回时先垂直收平至刘海底线再水平缩回待机位；过渡期间自适应切至 **120 Hz ProMotion**，静止后自动回落低功耗 **30 Hz**。
- **5 种手工像素猫咪品种 + 100% 纯像素宝石大眼**
  - 右键菜单随时切换并记忆 5 种原创像素猫：**三花奶猫**（紫褐眼）、**大橘猫**（翠绿眼）、**奶牛猫**（琥珀金眼）、**暹罗猫**（宝石蓝眼）、**英短蓝猫**（铜金眼）。
  - 唯一 `heroCat` 规范整数像素骨架（`96×84`），通过 GPU `CATransform3D` 与刘海外形原子同步缩放，从待机小猫到展开坐姿全程连续不消失、无 1 px 抖动。
  - 眼睛坚持 **100% 零抗锯齿纯像素绘制**（`8×8` 子像素网格：像素圆角眼白 + 品种专属像素虹膜 + 下弧提亮像素 + 随兴奋扩瞳的纯像素瞳孔 + 双像素星光高光 + 逐行步进像素眨眼），眼神实时平滑追随鼠标。
  - 支持 `idle`、`thinking`（托下巴小爪 + 抖耳 + 悬浮 `?`）、`working`（敲迷你像素键盘）、`done`（笑眼蹦跳冒星 + 自动展开卡片 + 50% 轻柔提示音）、`error`（`> <` 惊吓）五种状态。
  - **手感十足的摸猫互动**：展开后点击小猫触发 120 Hz GPU 压扁回弹（Squash & Stretch）+ 开心左右晃头 + `^ ^` 眯眼张嘴笑 + 双颊泛红 + 极速摇尾 + 多颗错落飘升像素爱心；连续点击还会触发连击爱心与金色星光爆发。
- **Apple Music 联动与摇头律动**
  - 通过 `DistributedNotificationCenter`（`com.apple.Music.playerInfo`）零轮询实时同步播放状态、曲名、歌手与专辑封面（未打开 Apple Music 时绝不自动拉起）。
  - 播放音乐时小猫随节拍自然**摇头晃脑**并冒出浮动像素音符 `♪`；展开卡片内置紧凑控制栏，支持**上一首 / 播放暂停 / 下一首**与一键唤起 Apple Music。
- **原创轻巧音效系统**
  - 内置 7 个原创 48 kHz 立体声 WAV 音效（暖卡林巴/木琴 + 轻柔泡泡滑音 + 摸猫呼噜颤音，由 [scripts/generate-sounds.py](scripts/generate-sounds.py) 纯代码生成，MIT 开源零版权依赖）。
  - 收起态后台状态切换保持静默不打扰其他应用，右键菜单一键开关音效（状态持久化）。
- **自动检测与一键更新（可一键关闭后台联网）**
  - 默认开启每 `24 h` 后台版本检测（首次启动自带 24 h 宽限期），通过 GitHub Release 固定签名清单 `update-v1.json` 绕过 API 限流，收起态静默不打扰；发现新版本后在展开卡片内与右键菜单温和提示。
  - 点击「一键更新」即自动完成流式下载、`CryptoKit` Ed25519 + SHA-256 验签、解压预检、APFS 单步原子交换与自动重启（新版启动异常自动回滚旧版），完整保留小猫品种、音效音量及默认 `/Applications/NotchCat.app` 下的 Antigravity Hook。
  - 右键菜单「更新 → 自动检测更新」可随时关闭；关闭后立即取消在途任务与定时调度，恢复零后台联网状态（仅在手动点「检查更新…」时发起单次请求）。
- **轻量构建与隐私边界**
  - 无 Electron、无 Xcode 工程依赖，仅用 `CommandLineTools` 编译，核心二进制仅几百 KB。
  - Hook 仅注册 `PreInvocation`、`PostToolUse`、`PostInvocation`、`Stop`（不注册 `PreToolUse`，绝不拦截审批）；仅监听 `0700`/`0600` 私有 Unix Domain Socket；无遥测、不上传会话数据、不落盘日志；默认开启 GitHub Release 版本检测，右键菜单一键关闭后即无后台联网。

## 构建与安装

需要 macOS 15.0+（Apple Silicon / `arm64`）与 Xcode Command Line Tools（`swiftc` / `clang`）。

```sh
chmod +x scripts/*.sh
./scripts/build.sh --install
open -a /Applications/NotchCat.app
```

> 首次在展开卡片中点击 Apple Music 播放控制按钮时，macOS 会弹出一次「允许 NotchCat 控制音乐」自动化权限提示，点允许即可。由于当前开源包采用本地 ad-hoc 签名，覆盖升级到新版本后 macOS 15+ 可能会使旧版自动化授权静默失效，届时在「系统设置 → 隐私与安全性 → 自动化」中重新勾选 NotchCat 即可。

## 接入 / 卸载 Antigravity Hook

```sh
# 写入 ~/.gemini/config/hooks.json 的 "notchcat" 键（保留已有其他键，首次自动备份）
./scripts/install-hooks.sh

# 仅移除 "notchcat" 键，并可选清理 socket/lock
./scripts/uninstall-hooks.sh --clean-socket
```

接入后新开一个 Antigravity 会话（或重启一次 Antigravity）即可实时联动。

- **全像素视觉与自动提醒**
  - 内置开源 [Fusion Pixel 12px Proportional](https://github.com/TakWolf/fusion-pixel-font)（SIL OFL 1.1）中英日韩像素字体，全卡片按 `12 pt` 整数像素网格排版，与像素猫与黑白 Apple Music 图标浑然一体。
  - Antigravity 一轮思考与执行全部完成（`done`）时，卡片自动静默展开 `4.8 s`，方便一键点击「打开 Antigravity」切回查看结果（不打断其他应用声音沉浸感）。

## 开源协议

本项目代码基于 [MIT License](LICENSE) 开源；内置字体 [Fusion Pixel Font](Resources/fonts/OFL-fusion-pixel.txt) 遵循 SIL Open Font License 1.1。
