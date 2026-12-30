pareo_preview() {
    # Foundry 提供的网页预览和目录浏览沿用原入口。
    if (( $+functions[foundry_preview_markdown] )) && [[
        ${1-} == --web || ( $# == 1 && -d $1 ) || ( $# == 0 && -t 0 )
    ]]; then
        foundry_preview_markdown "$@"
    else
        "$HOME/.local/bin/pareo" "$@"
    fi
}
if [[ -x "$HOME/.local/bin/pareo" ]]; then
    alias pr=pareo_preview
fi
