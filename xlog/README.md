# ohos_mars_xlog

mars xlog for HarmonyOS

## 安装

```shell
ohpm i @devzeng/xlog
```

OpenHarmony ohpm 环境配置等更多内容，请参考[如何安装 OpenHarmony ohpm 包](https://ohpm.openharmony.cn/#/cn/help/downloadandinstall)

## 使用

1、初始化

```javascript
const builder = new XLogBuilder();
builder.logDir = this.context.filesDir + '/logs'; // 必填，日志的输出路径，如 getContext(this).filesDir + "/logs"
builder.namePrefix = "mylog"; // 必填，日志文件的前缀名称
builder.logLevel = LogLevel.LEVEL_ALL; // 可选，设置日志输出等级
builder.mode = LogMode.Async; // 可选，设置日志写入模式
builder.consoleLog = true; // 可选，是否同时将日志打印到console
builder.pubKey = ""; // 可选，空字符串表示不加密；非空时必须为 128 个十六进制字符
builder.maxFileSize = 50 * 1024 * 1024; // 可选，设置单个日志文件的最大值，单位字节，默认50M；0 表示不按大小切分
builder.maxAliveTime = 7 * 24 * 60 * 60; // 可选，设置日志文件的保存时间，单位秒，默认7天，最小 86400
const initialized = XLog.init(builder); // 失败返回 false，重复初始化返回 true
```

`init()` 失败时会通过 HiLog 记录原因；请检查 `logDir` 是否可创建和写入且不超过 360 UTF-8 字节、`namePrefix` 是否包含路径分隔符或超过 128 个 UTF-8 字节，以及数值配置和 pubKey 是否合法。`flushLog()` 会同步刷新默认实例；单条日志正文超过 65535 UTF-8 字节时会截断并追加 `[truncated]`。多个 ArkTS 运行时中只允许一个 owner，非 owner 的 `init()` 返回 false；活动默认实例的日志等级、模式、文件大小、保留期和 console 设置仅 owner 可修改，未打开 appender 时仍可设置进程级默认值。不支持多运行时同时写同一默认实例。

2、打印

```
XLog.d("tag", "xxxxxxx");
XLog.i("tag", "xxxxxxx");
XLog.w("tag", "xxxxxxx");
XLog.e("tag", "xxxxxxx");
XLog.f("tag", "xxxxxxx");
XLog.printErrStackTrace("tag", error, "xxxx");
```