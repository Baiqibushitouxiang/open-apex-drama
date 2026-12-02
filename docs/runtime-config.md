# 运行时配置（runtime.json）

仓库根目录的 `runtime.json` 是线上可改的运行时开关，改完推到 `master` 即可生效，
不需要重新发版。目前只有一项：播放取址通道。

```json
{
  "playback": {
    "channel": ""
  }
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
