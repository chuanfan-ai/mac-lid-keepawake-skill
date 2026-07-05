# Mac 合盖继续工作 Skill

这是一个给 AI 智能体使用的 macOS 本机工具模板。它可以生成一个小型 SwiftUI 应用，让 MacBook 合盖后继续运行任务，同时尽量关闭显示器/背光以降低耗电和发热。

## 适用场景

- 用户希望 MacBook 合盖后继续跑下载、转码、训练、自动化、长任务。
- 用户不希望合盖后屏幕继续亮着。
- 用户希望用一个本机小 App 一键启动、停止和恢复系统睡眠设置。

## 仓库内容

- `app-template/`：可直接构建的 macOS SwiftUI 应用模板。
- `skills/mac-lid-keepawake/`：给 Codex/Claude Code 等智能体读取的 Skill。
- `scripts/build_app.sh`：从模板构建 `合盖继续工作.app`。

## 快速构建

```sh
./scripts/build_app.sh
```

生成结果在：

```text
dist/合盖继续工作.app
```

## 核心逻辑

- 普通防睡眠：使用 `caffeinate -dimsu`。
- 合盖继续工作：临时设置 `pmset -a disablesleep 1 sleep 0`。
- 停止恢复：恢复启动前的 `sleep` 值，并执行 `pmset -a disablesleep 0`。
- 合盖灭屏：应用检测 `AppleClamshellState`，合盖时执行 `pmset displaysleepnow`。

## 安全提醒

合盖继续工作会让电脑持续运行。请保持通风，长任务结束后点击应用里的“停止并恢复”。
