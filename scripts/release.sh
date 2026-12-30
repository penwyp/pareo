#!/usr/bin/env bash
set -euo pipefail

app="${1:?missing Pareo.app path}"
cli="$HOME/.local/bin/pareo"
target="$app/Contents/MacOS/pareo"

if [[ "$app" != /* ]]; then
    echo "PAREO_APP 需要使用绝对路径" >&2
    exit 1
fi
if [[ -e "$cli" || -L "$cli" ]]; then
    if [[ ! -L "$cli" || "$(readlink "$cli")" != "$target" ]]; then
        echo "已有其他命令占用 ${cli}，已停止安装" >&2
        exit 1
    fi
fi
mkdir -p "$HOME/.local/bin"

swift scripts/install.swift "$app"
codesign --verify --deep --strict "$app"
if [[ ! -L "$cli" ]]; then
    ln -s "$target" "$cli"
fi

rm -rf -- dist/Pareo.app
printf '已安装 %s 和 %s\n' "$app" "$cli"
