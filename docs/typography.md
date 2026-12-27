# 字体方案与合规说明

> 结论先说：当前只用 **Inter**（SIL Open Font License 1.1）承载拉丁字母与数字，中文交给系统字体回退。
> 应用里 **没有** 任何商业字体，也没有「不可商用」字体，免费发布、开源、商用分发都不侵权。

## 1. 现状

| 项目 | 内容 |
| --- | --- |
| 打包字体 | Inter 400 / 500 / 600 / 700 / 800 / 900（6 个 .ttf，合计约 2.5 MB） |
| 字体许可 | SIL Open Font License 1.1（可免费商用、可嵌入、可修改、可再分发；仅禁止单独售卖字体本体） |
| 许可证文件 | `lib/assets/fonts/LICENSE_Inter.txt`，并随安装包以 `LicenseRegistry` 之外的纯文本形式保留在仓库 |
| 中文 | 不打包，走系统字体（见下方回退链） |
| 回退链 | `Microsoft YaHei UI` → `Microsoft YaHei` → `PingFang SC` → `Hiragino Sans GB` → `Noto Sans CJK SC` → `Noto Sans SC` → `Source Han Sans SC` → `WenQuanYi Micro Hei` → `sans-serif` |
| 代码位置 | `lib/ui/app_theme.dart` 的 `AppTheme.fontFamily` / `AppTheme.fontFamilyFallback`；`pubspec.yaml` 的 `flutter: fonts:` |

为什么中文不打包：一套可用字重的中文字体动辄 8 MB/字重，四字重就是 30 MB+，对一个免费软件的分发包和更新流量都不划算；
而「拉丁/数字打包 + 中文用系统字体」在视觉上几乎看不出差别，因为界面里的中文主要由系统字体承担，读者本来就熟悉它的字形。

## 2. 已移除的字体

底座仓库原先自带 **HarmonyOS Sans SC** 四个字重（约 32 MB）。核查其 `LICENSE_HarmonyOS_Sans.txt` 后确认：

- 允许免费商用、允许随软件打包分发，**但要求「在软件中显著声明使用了 HarmonyOS Sans」**；
- **禁止对字体做任何修改**（也就是说不能裁剪子集）；
- 字体本体不得单独再分发或售卖。

它不算「侵权」，但属于**厂商自有许可**，不是开源许可，且体积大、不能裁剪。为了不让人怀疑「免费软件用了谁的商业字体」，
本次把它从 `pubspec.yaml` 中摘掉（文件仍留在 `lib/assets/fonts/` 未删除，想切回可直接挂回去）。

## 3. 可选的「不侵权」字体清单

全部为 SIL OFL 或同等宽松许可，可免费商用、可随软件打包、可裁剪子集。

| 字体 | 许可 | 中文 | 体积（单字重） | 气质 | 适合度 |
| --- | --- | --- | --- | --- | --- |
| **Inter**（当前在用） | OFL 1.1 | 无 | ~0.4 MB | 中性、几何、数字极清楚（时长/码率/音质全靠它） | ★★★★★ 拉丁/数字首选 |
| **思源黑体 / Noto Sans SC** | OFL 1.1 | 有 | ~9 MB（可裁到 2–3 MB） | 现代无衬线，与液态玻璃很搭 | ★★★★☆ 想要「中文也统一」时选它 |
| **思源宋体 / Noto Serif SC** | OFL 1.1 | 有 | ~10 MB | 偏文艺、书卷气 | ★★☆☆☆ 做歌词/专辑文案可用，界面不合适 |
| **霞鹜文楷 LXGW WenKai** | OFL 1.1 | 有 | ~10 MB | 手写楷味、亲和 | ★★☆☆☆ 界面偏软，适合「歌词页」单点使用 |
| **MiSans** | 小米自有许可（免费商用） | 有 | ~10 MB | 小米系统味，干净 | ★★★☆☆ 可商用但同 HarmonyOS 一样是厂商许可 |
| **得意黑 Smiley Sans** | OFL 1.1 | 有 | ~2 MB | 斜切、有设计感，标题字 | ★★★☆☆ 只建议 Title 用，正文不适合 |
| **Maple Mono / JetBrains Mono** | OFL 1.1 | 无 | ~0.2 MB | 等宽、技术感 | ★★★★☆ 若要显示时间码/码率可做 secondary |
| **HarmonyOS Sans SC** | 华为自有许可 | 有 | ~8 MB/字重 | 中性现代 | ★★☆☆☆ 免费商用但不可修改、需显著声明 |

### 想换中文（示例）

1. 下载 Noto Sans SC 的 `Regular/Medium/Bold` 三个 `.ttf`，放到 `lib/assets/fonts/`；
2. `pubspec.yaml` 里新增 `family: NotoSansSC` 及三个 `asset` + `weight`；
3. `lib/ui/app_theme.dart` 把 `fontFamily` 改成 `'NotoSansSC'`，`fontFamilyFallback` 里删掉已经打包的那一项；
4. `flutter build windows --release` 重新出包（体积会增加约 25–30 MB）。

如果只想让中文更统一又不想增重，可保留当前方案，把 Windows 的「微软雅黑」换成系统自带的其他字体做对照，
但**不建议**为了统一去打包任何厂商自有许可字体——这才是「免费软件被质疑侵权」的高发点。

## 4. 一句话回答「现在会不会侵权」

不会。当前分发的字体只有 Inter（OFL 1.1，明确允许商用与嵌入），其余字形来自用户自己系统里的字体，
软件不再分发它们，也不存在「随包分发商业字体」的问题。
