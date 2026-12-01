#!/bin/bash
# 双击运行：编译面包 → 安装到 ~/BreadDestroyer → 播放一次演示（不会删除任何文件）
cd "$(dirname "$0")" || exit 1
if ! command -v swiftc >/dev/null; then
  echo "没找到 swiftc（Swift 编译器）。请先在终端运行： xcode-select --install"
  read -n1 -p "按任意键关闭…"; exit 1
fi
mkdir -p ~/BreadDestroyer
OUT=~/BreadDestroyer/BreadBurn
ok=0
echo "编译中…（默认 SDK）"
if swiftc -O BreadBurn.swift -o "$OUT" 2>build_log.txt; then ok=1; fi
if [ $ok -eq 0 ]; then
  echo "默认 SDK 编译失败，尝试其他 SDK…"
  for sdk in /Library/Developer/CommandLineTools/SDKs/MacOSX*.sdk \
             /Applications/Xcode*.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX*.sdk; do
    [ -d "$sdk" ] || continue
    echo "  尝试：$sdk"
    if swiftc -O -sdk "$sdk" BreadBurn.swift -o "$OUT" 2>build_log.txt; then ok=1; echo "  成功"; break; fi
  done
fi
if [ $ok -eq 1 ]; then
  cp config.json ~/BreadDestroyer/config.json
  rm -f ~/BreadDestroyer/bread_*.png
  cp bread_*.png ~/BreadDestroyer/
  echo "编译完成，播放演示…"
  "$OUT" --demo
  echo "演示结束。"
else
  echo
  echo "编译失败（错误已保存到 build_log.txt）。"
  if grep -q "SDK is not supported by the compiler" build_log.txt 2>/dev/null; then
    echo "原因：命令行工具（Swift 编译器）版本比系统 SDK 旧。解决办法二选一："
    echo "  A) 打开 系统设置 → 通用 → 软件更新，安装『Command Line Tools』更新，然后再双击本文件。"
    echo "  B) 在终端依次运行："
    echo "       sudo rm -rf /Library/Developer/CommandLineTools"
    echo "       xcode-select --install"
    echo "     装完后再双击本文件。"
  else
    tail -n 30 build_log.txt
  fi
fi
read -n1 -p "按任意键关闭…"
