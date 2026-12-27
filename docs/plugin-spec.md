# 音源插件规范 v0.1

Sonora的软件本体**不包含任何音乐源**。所有搜索、播放地址、歌词都来自用户自行导入的音源插件。

## 1. 插件是什么

一个插件 = 一份 JSON 清单（manifest）。放进应用后，宿主按清单声明的接口取数据。

```json
{
  "id": "my_source",
  "name": "我的音源",
  "version": "1.0.0",
  "author": "your-name",
  "description": "示例说明",
  "type": "declarative",
  "platforms": ["kw", "wy"],
  "qualities": ["128k", "320k"],
  "allowHosts": ["api.example.com"],
  "config": { "endpoints": { } }
}
```

### 字段说明

| 字段 | 必填 | 说明 |
|---|---|---|
| `id` | ✅ | 2–32 位小写字母/数字/`_`/`-`，全局唯一 |
| `name` | ✅ | 显示名称 |
| `type` | ✅ | `declarative`（声明式）或 `lx_script`（洛雪脚本，v0.3 起支持） |
| `platforms` | ✅ | 支持的平台，见下表 |
| `qualities` | ✅ | 支持的音质，见下表 |
| `allowHosts` | ⭕ | 域名白名单。填了之后，超出白名单的请求会被直接拒绝 |
| `config` | ✅ | 插件配置。声明式插件放 `endpoints`，脚本插件放 `script` |

### 平台与音质取值（必须与洛雪一致）

| 平台 | 含义 | | 音质 | 含义 |
|---|---|---|---|---|
| `kw` | 酷我 | | `128k` | 标准 |
| `kg` | 酷狗 | | `320k` | 高品 |
| `tx` | QQ音乐 | | `flac` | 无损 |
| `wy` | 网易云 | | `flac24bit` | Hi-Res |
| `sd` | 汽水音乐（Sonora 扩展） | | | |
| `mg` | 咪咕 | | | |
| `local` | 本地 | | | |

> 取值对齐的意义：社区里现成的洛雪 `.js` 音源脚本，不需要改一行代码就能被Sonora加载。
>
> `sd` 是 Sonora 的扩展键，洛雪协议里没有。社区脚本解析不到会直接忽略这个平台，
> 不影响既有插件；自研汽水插件可以用它声明。默认优先级（见
> `PlatformKey.priorityOrder`）是 `wy → tx → sd → kg → kw → mg → local`，即主推
> 网易云、QQ 音乐，汽水次之，聚合搜索结果按此顺序展示。

## 2. 声明式插件：endpoints

### 2.1 search（搜索）

```json
{
  "search": {
    "url": "https://api.example.com/search?kw={keyword}&page={page}&limit={limit}&platform={platform}",
    "method": "GET",
    "headers": { "Referer": "https://example.com" },
    "list": "data.list",
    "map": {
      "id": "rid",
      "title": "name",
      "artist": "singer",
      "album": "album",
      "cover": "pic",
      "duration": "interval"
    },
    "hasMore": true
  }
}
```

- `list`：从响应里取数组的路径
- `map`：字段映射。值可以是单个路径，也可以是**候选路径数组**，按顺序取第一个非空值

### 2.2 resolve（取播放地址）

```json
{
  "resolve": {
    "url": "https://api.example.com/url?id={songId}&quality={quality}&platform={platform}",
    "urlPath": "data.url",
    "headersPath": "data.headers"
  }
}
```

按音质分别配置（缺档位时自动往下降）：

```json
{
  "resolve": {
    "url": "https://api.example.com/url",
    "query": { "id": "{songId}", "level": "{quality}" },
    "qualities": {
      "128k": "https://api.example.com/url?id={songId}&level=standard",
      "320k": "https://api.example.com/url?id={songId}&level=high",
      "flac": "https://api.example.com/url?id={songId}&level=lossless"
    },
    "urlPath": ["data.url", "data.playUrl", "url"]
  }
}
```

### 2.3 lyric（歌词）

```json
{
  "lyric": {
    "url": "https://api.example.com/lyric?id={songId}",
    "lrcPath": "data.lyric",
    "krcPath": "data.krc",
    "translationPath": "data.tlyric",
    "romaPath": "data.roma"
  }
}
```

### 2.4 playlist（歌单，可选）

```json
{
  "playlist": {
    "url": "https://api.example.com/playlist?id={playlistId}&page={page}",
    "list": "data.songs",
    "namePath": "data.name",
    "coverPath": "data.cover",
    "descPath": "data.desc",
    "map": { "id": "id", "title": "name", "artist": "singer" }
  }
}
```

## 3. 模板占位符

`url` / `query` / `body` / `headers` 里都可以用 `{name}` 占位：

| 占位符 | 可用位置 | 含义 |
|---|---|---|
| `{platform}` | 全部 | 平台标识 `kw`/`kg`/`tx`/`wy`/`mg` |
| `{keyword}` | search | 搜索关键词（URL 中自动百分号编码） |
| `{page}` / `{limit}` | search、playlist | 分页 |
| `{songId}` | resolve、lyric | 平台内歌曲 id |
| `{quality}` | resolve | 音质标识 |
| `{playlistId}` | playlist | 歌单 id |

URL 模板中的占位值会做百分号编码；JSON body 中的占位值保持原文。未知占位符原样保留，方便发现清单写错。

## 4. 取值路径语法

支持三种写法：

| 写法 | 说明 |
|---|---|
| `data.list` | 逐层取字段 |
| `data.songs[0].url` | 取数组第 0 项 |
| `singers[].name` | 数组逐项取字段，结果为列表（拼歌手名常用） |

转文本时会自动处理：`[{name:"A"},{name:"B"}]` → `A / B`。

## 5. 时长的解析约定

`duration` 取值支持：秒数、毫秒数（≥100000 视为毫秒）、`mm:ss` 字符串。

## 6. 安全约束

- 声明了 `allowHosts` 时，请求域名必须在白名单内（支持 `example.com` 及其子域）
- 单请求默认 15s 超时，可在 endpoint 里用 `timeoutMs` 调整
- 单源搜索整体 15s 超时，超时只影响该源，不阻塞其它源

## 7. 洛雪脚本兼容（规划中，v0.3）

`type: "lx_script"` 的插件将被放进 QuickJS 沙箱执行，宿主提供以下垫片：

| 垫片 | 说明 |
|---|---|
| `lx.on(event, handler)` / `lx.send(event, data)` | 事件总线，与 `request` / `inited` 事件对接 |
| `lx.request(url, options, callback)` | 由 Dart 侧代发请求 |
| `fetch` / `XMLHttpRequest` | 同源 polyfill |
| `Buffer` | `Uint8Array` + base64 补丁 |
| `crypto` | md5 / sha1 / sha256 / AES / RSA |
| `zlib` | 解压支持 |

沙箱限制：初始化 6s 超时、解析 15s 超时、脚本体积上限、内存上限、域名白名单、禁止访问内网地址。
