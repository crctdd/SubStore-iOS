#!/usr/bin/env bash
set -euo pipefail
# 原生 App 不再打包网页前端。这里只从固定版本的 Sub-Store 前端源码里
# 打出代码框用的格式化 / 语言识别工具 native-editor-tools.js（JavaScriptCore 运行，无网页界面）。
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$ROOT/.build/frontend"
DEST="$ROOT/SubStore/Resources/Web"
FRONTEND_REPO="https://github.com/sub-store-org/Sub-Store-Front-End.git"
FRONTEND_REF="${FRONTEND_REF:-2.29.10}"

rm -rf "$WORK" "$DEST"
mkdir -p "$WORK" "$DEST"
touch "$DEST/.gitkeep"

git clone --depth 1 --branch "$FRONTEND_REF" "$FRONTEND_REPO" "$WORK/src"
cd "$WORK/src"
corepack enable
pnpm install --frozen-lockfile

bash "$ROOT/scripts/build_native_editor_tools.sh" "$DEST"
cp LICENSE "$DEST/LICENSE-Sub-Store-Front-End.txt" 2>/dev/null || true
printf '%s\n' "$FRONTEND_REF" > "$DEST/UPSTREAM_REF.txt"

echo "Editor tools built into $DEST"
