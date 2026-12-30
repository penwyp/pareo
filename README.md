# PenRead

本地只读的技术文档阅读器。终端用于扫读，macOS 应用用于追踪图中关系、对照正文和看宽表。打开单个文件就能用，文档无需导入，也不会上传。

```sh
pr README.md
pr --app README.md
pr --web README.md
pr --theme dark --width 120 README.md
pr --print README.md > preview.txt
cat README.md | penread -
```

`penread` 是命令本名。`pr` 是本机 Foundry 在交互式 zsh 中配置的别名。脚本请用 `penread`，避免误调用系统的 `/usr/bin/pr`。已打开的终端执行 `exec zsh` 后生效。本机保留 `pr-old` 作为旧入口。

## 终端

有图的文档会按列宽选择方向，窗口变化后重排。若宽度仍然不够，左右键横移。按 `/` 查找、`n` 或 `N` 继续查找、`g` 或 `G` 跳到开头或末尾、空格或 `b` 翻页、`o` 在应用中打开、`q` 退出。普通文档和目录沿用 Glow 的快捷键。可用 `pr --glow …` 透传原参数。

`--theme` 支持 auto、light、dark、paper 和 ink。终端的 paper、ink 分别映射到浅色、深色，另可用 notty、dracula 和 tokyo-night。输出到管道默认无颜色。

## 桌面与浏览器

打开「PenRead」后按 ⌘O 选文件，或从 Finder 的「打开方式」选择 PenRead。应用会跟随原地写入和原子替换，复用未改动的图。⌘J 切换目录，⌘F 查找正文和图中标签，⌘[ 返回，⌘R 重读。点击右上角设置可分别调整页面、图形、正文宽度和字号。

- 图表默认可超出正文栏宽度。自动模式下按 16 像素设计的流程图文字最多缩小到约 14 像素。空间不够时拖动或滚动，点击百分比可切换适宽，按住 ⌘ 滚轮缩放。
- 点击流程图节点显示其上下游，再次点击取消。固定图形后可以拖动分隔条，一边看图一边读正文。窄窗口会自动改为上下对照。按 Esc 退出图形全屏。
- 自动排版会尝试对齐汇入同一节点的独立起点，也可按图切回作者方向。遇到「兼容显示」可查看原始围栏或切回作者方向核对。解析失败时保留源码和错误位置。
- `--web` 生成离线页面，依赖项目的 dist 资源。浏览器预览为快照，文件监听、原生打开及返回由 App 提供。

## 安装与验证

macOS 14 及以上，Swift 工具链、Node.js 22.12 及以上、Glow 和 less。语料扫描用 ripgrep，浏览器回放需本机 Chrome 或设置 CHROME 可执行文件路径。

```sh
npm ci
npm run build
npm test
npm run interactions
npm run install:local
```

安装器写入 `/Applications/PenRead.app` 和指向项目源码的 `~/.local/bin/penread`，不会替换系统命令，也不修改默认文件关联。移动项目后需要重建软链接。单独使用其他 zsh 配置时，可将 `alias pr=penread` 加入配置。

App 默认仅加载文档目录内的本地位图，不主动加载远程资源。渲染缓存、网页快照及经标准输入送入 App 的文档位于 `~/Library/Caches/PenRead/`，其中可能包含原文。应用菜单可清除图形磁盘缓存。退出后可以删除该缓存目录清除所有快照。卸载时移走应用和上述软链接，新的 Foundry 终端会恢复旧入口。

[项目背景](docs/background.md) · [架构与边界](docs/architecture.md) · [实测与复现](docs/verification.md)
