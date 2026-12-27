# 音源插件规范

Cielora（天空之音）的软件本体**不包含任何音乐源**，插件也不随仓库分发。搜索、榜单、歌单、播放地址、歌词全部来自你自行导入的插件。

## 1. 支持的插件类型

| 类型 | 文件 | 状态 | 能力 |
|---|---|---|---|
| MusicFree 插件 | `.js` | ✅ 主力 | 搜索、榜单、歌单、歌手、专辑、每日推荐、取播放地址、歌词、封面 |
| 洛雪（LX）自定义源 | `.js` | ⚠️ 仅保存 | 运行时尚未接入，导入后不参与搜索与播放 |

两类插件都跑在同一套 **QuickJS** 引擎里（全平台单一引擎，不做 JavaScriptCore 双引擎），每个插件一个独立运行时，互不影响。

## 2. 导入方式

设置 →「音乐源」→「添加音源」，三种都支持：

1. **粘贴脚本地址**：填 `.js` 的直链，应用下载后入库
2. **选择本地文件**：也可以直接把 `.js` 拖进窗口
3. **粘贴订阅索引**：MusicFree 生态常见的 `index.json`，一次把里面列出的插件全部导入

订阅索引的结构（只列宿主用到的字段）：

```json
{
  "name": "某个订阅源",
  "baseUrl": "https://example.com/plugins/",
  "plugins": [
    { "name": "示例音源", "version": "1.2.0", "file": "wy.js", "url": "https://example.com/plugins/wy.js" }
  ]
}
```

`url` 优先；没有 `url` 时用 `baseUrl` + `file` 拼。每个插件单独下载、单独入库，最后汇总「成功 N 个，失败 M 个」。

下载地址如果是 GitHub raw 或 jsDelivr，直连失败时会自动换镜像重试一次。

## 3. MusicFree 插件接口

宿主按能力逐个探测插件导出的函数，插件只实现自己支持的那几个即可。**最小可播放集合是三个**：`search` / `getMediaSource` / `getLyric`。

| 宿主能力 | 调用的插件函数 | 说明 |
|---|---|---|
| 搜索 | `search(query, page, type)` | `type` 为 `music` / `album` / `artist` / `sheet` |
| 取播放地址 | `getMediaSource(mediaItem, quality)` | 返回 URL 字符串，或 `{url, headers}` |
| 歌词 | `getLyric(mediaItem)` | 返回 LRC 文本或 `{rawLrc, translation}` |
| 榜单 | `getTopLists()` / `getTopListDetail(item, page)` | 排行榜页 |
| 推荐歌单 | `getRecommendSheetTags()` / `getRecommendSheetsByTag(tag, page)` | 每日推荐与歌单广场 |
| 歌单详情 | `getMusicSheetInfo(item)` / `getPlaylistInfo(item, page)` | 歌单里的曲目 |
| 歌手作品 | `getArtistWorks(artistItem, page, type)` | 歌手页 |
| 专辑信息 | `getAlbumInfo(albumItem)` | 专辑页 |

插件声明的平台、音质会在导入后被宿主读取，用于搜索时的平台分组和取链时的降档。

## 4. 平台键与音质键

| 平台 | 含义 | | 音质 | 含义 |
|---|---|---|---|---|
| `kw` | 酷我 | | `128k` | 标准 |
| `kg` | 酷狗 | | `320k` | 高品 |
| `tx` | QQ 音乐 | | `flac` | 无损 |
| `wy` | 网易云 | | `flac24bit` | Hi-Res |
| `mg` | 咪咕 | | | |
| `sd` | 汽水音乐 | | | |
| `local` | 本地 | | | |

平台键沿用洛雪命名，社区的现成脚本不用改一行就能被识别。默认展示优先级见 `PlatformKey.priorityOrder`：`wy → tx → sd → kg → kw → mg → local`。

## 5. 沙箱提供的能力

插件里可以直接用下面这些全局对象，不需要自带 polyfill：

| 能力 | 说明 |
|---|---|
| `fetch` / `axios` | `axios` 是内置 shim，`get` / `post` / `request` 可用；请求统一由 Dart 侧代发 |
| `setTimeout` / `clearTimeout` | 用于插件内部的异步等待 |
| `TextEncoder` / `atob` / `btoa` | 编码转换 |
| `Buffer` | 最小实现，`Uint8Array` + base64 |
| `require` | 最小 CommonJS 环境，内置 `axios`、`qs` 两个常用依赖 |
| `crypto` | md5 / sha1 / sha224 / sha256 / sha384 / sha512、AES（含 CBC）、RSA |
| `console.log` 等 | 转发到应用日志，`设置 → 日志` 里能看到，前缀带插件名 |
| 私有存储 | 每个插件一份独立 JSON，按 key 读写，用于缓存 token / cookie |

## 6. 安全与限制

- 请求只允许 `http` / `https`，其他协议直接拒绝
- 单次请求默认 15s 超时，可在插件请求参数里调整
- 单次响应体上限 **4 MB**，超出直接中断
- 单源搜索整体 15s 超时，超时只影响该插件，不阻塞其它插件
- 宿主会带上自己的 UA（`Cielora/<版本>`）；插件也可以覆盖
- 每个插件一个独立 QuickJS 运行时，插件崩溃或死循环只影响自己

## 7. 取链与兜底策略

导入多个插件后由 `SourceManager` 统一调度，一首歌的取链顺序是：

1. **直链缓存**：4 分钟内同一首歌复用上次的地址
2. **原源取链**：按音质从高到低降档重试（`flac24bit → flac → 320k → 128k`）
3. **同平台换源**：装了两个都支持网易云的插件时，第一个失败自动换第二个
4. **跨平台兜底**：拿「歌名 + 歌手」指纹去**其它平台**的源里搜同一首歌再取链

第 4 步是关键：插件覆盖的平台往往互斥（汽水插件只管汽水、酷我插件只管酷我），只换源不换平台的话，某个平台一挂就彻底播不了。

结果按「歌名 + 歌手」指纹去重（忽略大小写、括号补充说明、标点与空白），聚合搜索结果里同一首歌只占一条。

## 8. 失败类型与提示

宿主把插件异常归类成下面几种，界面按这个给提示：

| 类型 | 含义 |
|---|---|
| `notReady` | 插件没加载起来 / 缺脚本内容 |
| `unsupportedPlatform` | 插件不支持这个平台 |
| `unsupportedQuality` | 插件没有这个音质 |
| `noCopyright` | 上游无版权、已下架，或插件没返回地址 |
| `notFound` | 没搜到 |
| `network` / `timeout` | 网络失败 / 超时 |
| `scriptError` | 插件脚本自身抛错 |
| `expired` | 直链过期 |

**关于 HTTP 429**：不少插件取链时会请求作者自建的中转服务（常见于解析 VIP 直链）。这类服务额度用尽或被限流时返回 429，插件只会抛一句「后端返回异常」。宿主识别到这种情况会直接提示「这个音源自己的取链服务超额了（HTTP 429），换一个音源或稍后再试」——这是插件服务端的问题，换插件或等作者恢复即可。

## 9. 已知限制

- 洛雪 `.js` 运行时未接入，导入后只保存、不工作
- 每日推荐、排行榜、歌单的曲目能不能播，取决于是否装了能取链的插件
- 插件自建中转一旦挂掉，该插件的取链能力就随之失效，只能等作者恢复或换插件

## 10. 自测插件是否可用

仓库里带两个真实插件探针，装上 DLL 后可以直接跑，不用开界面：

```powershell
# 单个/批量插件：初始化、搜索、取链、歌词
$env:LIBQUICKJSC_TEST_PATH='build\windows\x64\runner\Release\quickjs_c_bridge_plugin.dll'
$env:SONORA_PROBE_DIR='D:\path\to\plugins'      # 放 .js 的目录
$env:SONORA_PROBE_QUERY='晴天'
flutter test test/real_plugin_batch_probe_test.dart

# 跨平台兜底：验证某平台的曲子能否被其它平台的源接上
$env:SONORA_PROBE_FROM='wy'
$env:SONORA_PROBE_TITLE='独家记忆'
$env:SONORA_PROBE_ARTIST='陈小春'
flutter test test/real_cross_platform_probe_test.dart
```

打开 `$env:SONORA_DEBUG_HTTP='1'` 还能看到插件发出的每一条 HTTP 请求、状态码与响应片段，定位「搜索正常但取不到链」这类问题最快。

> 这些测试用的环境变量前缀是 `SONORA_`，属于改名前的历史命名，代码里还没改，照抄即可。
