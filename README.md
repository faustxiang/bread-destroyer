# 派面包摧毁它 (bread-destroyer)

macOS 小玩具：在 Finder 里右键文件 → 「派面包摧毁它」，桌面上出现一只猫「面包」，走到文件旁边喷火把它烧掉（文件会进废纸篓）。

## 安装
1. 双击 `install.command`（需要 Xcode 命令行工具：`xcode-select --install`），会编译并播放一次演示。
2. 打开「自动操作」→ 新建「快速操作」→ 接收「文件或文件夹」、位于「访达」→ 添加「运行 Shell 脚本」（传递输入：作为自变量），内容：
   ```
   ~/BreadDestroyer/BreadBurn "$@"
   ```
3. 保存，名称填 `派面包摧毁它`（菜单文字可自定义）。

## 自定义
编辑 `~/BreadDestroyer/config.json`：`catName`、`catSize`、`walkSpeed`、`fireSeconds`、`fireEmoji`、`showLabel` 等。

## 说明
- 演示模式：`~/BreadDestroyer/BreadBurn --demo`（不会删除任何文件）。
- 猫的图片素材由一张猫照片抠图拆分而成，使用前请确认你对素材拥有使用权。
