# ohos_mars_xlog

mars xlog for HarmonyOS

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

`init()` 失败时会通过 HiLog 记录原因；请检查 `logDir` 是否可创建和写入且不超过 360 UTF-8 字节、`namePrefix` 是否包含路径分隔符或超过 128 个 UTF-8 字节，以及数值配置和 pubKey 是否合法。`flushLog()` 会同步刷新默认实例；单条日志正文超过 65535 UTF-8 字节时会截断并追加 `[truncated]`。多个 ArkTS 运行时中只允许一个 owner，非 owner 的 `init()` 返回 false；不支持多运行时同时写同一默认实例。

2、打印

```
XLog.d("tag", "xxxxxxx");
XLog.i("tag", "xxxxxxx");
XLog.w("tag", "xxxxxxx");
XLog.e("tag", "xxxxxxx");
XLog.f("tag", "xxxxxxx");
XLog.printErrStackTrace("tag", error, "xxxx");
```

## 开发与上游同步

Native 源码来自 [Tencent/mars](https://github.com/Tencent/mars)，版本固定在 `mars-sync.json`。当前仓库只维护补丁和项目自有代码，不提交上游源码；`xlog/src/main/cpp/mars/` 是同步生成目录，`.mars-sync/` 是本地缓存和临时 worktree，均已加入 `.gitignore`。

首次克隆后先复制构建配置（已有 `build-profile.json5` 时不要覆盖本机签名配置），再同步上游源码：

```shell
cp build-profile.json5.example build-profile.json5
python3 scripts/mars_sync.py sync
```

真机调试所需的签名配置请在 DevEco Studio 中按本机环境设置；`build-profile.json5` 已加入 `.gitignore`，不要提交个人签名材料。

该命令会获取固定版本、按 `patches/mars/series` 的顺序应用补丁，并只导出 xlog 所需的 `xlog`、`comm`、`boost`、`zstd`。之后可直接用 DevEco Studio 构建；普通 IDE 构建不会自动访问网络。若只需验证补丁能否应用：

```shell
python3 scripts/mars_sync.py check
```

### 修改上游补丁

不要直接修改 `xlog/src/main/cpp/mars/`，重新同步时这些改动会被覆盖。需要修改上游既有文件时：

```shell
python3 scripts/mars_sync.py edit
# 在 .mars-sync/edit 中修改 mars/ 下的文件，然后提交：
git -C .mars-sync/edit add -A
git -C .mars-sync/edit commit -m "your patch description"

python3 scripts/mars_sync.py export-patches
python3 scripts/mars_sync.py sync
```

`export-patches` 会重新生成补丁并更新 `patches/mars/series`。CMake、NAPI 和 ArkTS 属于当前项目自有代码，可直接修改，不需要做成补丁。

### 更新上游版本

```shell
python3 scripts/mars_sync.py update --ref master
```

脚本只有在新版本上成功应用补丁并完成同步后才更新 `mars-sync.json` 的 `revision`。如果发生冲突，版本号保持不变；按照命令输出在 `.mars-sync/conflict` 中解决并提交，再执行：

```shell
python3 scripts/mars_sync.py export-patches --worktree .mars-sync/conflict
python3 scripts/mars_sync.py update --ref master
```

使用本地 mars 仓库调试时，可在 `sync`、`check`、`edit` 或 `update` 命令后添加 `--upstream /path/to/mars`；该路径只用于本次命令，不会写入配置。

命令行构建前如提示 `DEVECO_SDK_HOME` 无效，可执行（路径按本机 DevEco 安装位置调整）：

```shell
export DEVECO_SDK_HOME=/Applications/DevEco-Studio.app/Contents/sdk
```
