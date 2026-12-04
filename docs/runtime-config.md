# 运行时配置（runtime.json）

仓库根目录的 `runtime.json` 是线上可改的运行时开关，改完推到 `master` 即可生效，
不需要重新发版。目前只有一项：播放取址通道。

```json
{
  "playback": { "channel": "" },
  "signer": { "url": "", "token": "", "scope": "playback" }
}
```

## channel 取值

| 取值 | 行为 |
|---|---|
| `""`（默认） | 回退链：V5 → video_tab → 旧播放接口 |
| `v5` | 只用 V5 手机端接口 |
| `video_tab` | 只用 video_tab 通道 |
| `legacy` | 只用旧播放接口（`reading.snssdk.com` 的 `/novel/player/video_model/v1/`）|

无法识别的取值按 `""` 处理——配置写错时宁可回退，也不要一集都播不了。

## 为什么需要它

红果对播放接口的放行是按通道、按时间窗切换的：2026-12-02 实测，开窗时 V5 的六种
参数变体（版本号、device_level、明文去 gzip、尾斜杠、无 Cookie）全部返回完整模型，
而同一秒的 `video_tab` 全空；闭窗时三条通道一起空。历史上还出现过只有 `video_tab`
通、V5 全空的一轮。

同一天的抓包还看到：官方客户端自己打 V5 也是 200 空体，它靠 `reading.snssdk.com`
上的旧接口 `/novel/player/video_model/v1/` 拿到模型。所以旧接口单列成 `legacy` 通道，
主机与请求体都按官方的形状发。通道既然会来回切，就不该写死在客户端里。

## signer：签名服务

`signer.url` 填 openhongguo-signer 的地址（例如 `http://192.168.1.10:19830`）后，
所有带签名的请求改由签名服务出签名，SDK 内置签名不再使用。

为什么需要它：2026-12-02 抓包验证，服务端只认签名服务（真 libmetasec）产出的
`x-medusa`——把 `x-gorgon`/`x-argus`/`x-ladon` 全去掉仍能取到 15980 字节模型，
去掉 `x-medusa` 立刻 0 字节；而 SDK 内置的那档 medusa 已经被判空。

本机一条命令就能起签名服务（需要 Docker）：

```sh
docker run -d --name openhongguo-signer -p 19830:19830 beilunyang/openhongguo-signer:latest
```

`signer.token` 只在服务端设置了 `SIGNER_TOKEN` 时填写。留空即沿用内置签名。

`signer.scope` 决定哪些请求交给签名服务：

| 取值 | 行为 |
|---|---|
| `playback`（默认） | 只签播放取址（`/novel/player/video_model`、`/multi_video_model`），其余走内置签名 |
| `all` | 所有带签名的请求都交给签名服务 |

线上统计（2026-12-03，30 分钟 6,900 次）：弹幕 57%、播放 26%、详情 6%、列表 11%，
而目录/详情/弹幕用内置签名实测都正常——只签播放能把签名量压到约三成。
如果哪天目录接口也开始被卡，把 scope 改成 `all` 即可，不用发版。

安装包里另外内置了一份默认签名服务（代码常量），用于**一次配置都没拉到**的情况
（新装 + 镜像不可达）：此时仍走签名服务，不会因为拿不到配置就播不了。网络配置
只作为覆盖项。

签名服务本身不可用时（连不上、返回错误），本次会话会自动降级回 SDK 内置签名，
避免整个应用播不了；「设置 → 存储与缓存 → 刷新运行时配置」可以恢复使用签名服务。
签名服务在客户端创建时读一次，改完配置需要在存储页点一下刷新。

## 读取方式

`RuntimeConfig.load()` 在 `main()` 里非阻塞执行，按镜像链依次尝试：

1. `https://xget.xi-xu.me/gh/<owner>/<repo>/raw/master/runtime.json`
2. `https://cdn.jsdelivr.net/gh/<owner>/<repo>@master/runtime.json`
3. `https://fastly.jsdelivr.net/gh/<owner>/<repo>@master/runtime.json`
4. `https://raw.githubusercontent.com/<owner>/<repo>/master/runtime.json`

成功读到后写进 SharedPreferences 并缓存 6 小时；缓存未过期不再请求。所有镜像都失败
时沿用上一次缓存，没有缓存就是默认回退链——配置拿不到不影响启动。

## 生效时机

- 冷启动：先应用缓存，再决定是否刷新；开关改动最迟在一个缓存周期（6 小时）后生效。
- 已解析过的分集仍用本地缓存地址，不受开关影响；只有新的取址请求走新通道。

## 边界

开关只决定「向哪个接口要地址」，不改变签名方式，也绕不过服务端的放行策略。
服务端整轮拒绝匿名取址时，三条通道都会返回 200 空体，这与开关无关。
