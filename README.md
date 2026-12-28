# Il2CppResolver-iOS — 完整 SDK Dump（PlayCover / Xcode 可用）

在 [Aethereux/Il2CppResolver-iOS](https://github.com/Aethereux/Il2CppResolver-iOS)（`7cac12c`）基础上补齐的运行时 SDK Dumper。注入后自动等待 IL2CPP 初始化，枚举全部 Image / Class / Field / Property / Method，生成 `dump.cs`、`script.json`、`il2cpp.h`、`Assembly/*.cs`、`StaticClasses.h`、`TypeInfos.h`、`ida_py3.py`、`dump.log`。

**已在本机 PlayCover 4.0.0 的 CF Mobile（Unity 2022 iOS IL2CPP）副本上实测完整跑通**：85 个镜像、49,309 个类、343,712 字段、447,805 方法、446,589 条 `script.json` 方法记录，`errors=0`，dump 完成后游戏进程仍存活。实测产物已打包为 `dist/CF_Il2CppSDK.zip`。本仓库提交完整源码、Xcode 工程、构建脚本、宿主端测试，以及 `dist/` 下两个已编译 dylib 和 PlayCover 压缩包；实测游戏 SDK dump（`dist/CF_Il2CppSDK.zip` 与解压目录 `dist/Il2CppSDK/`）属于本地运行产物，未提交到仓库。

---

## 一、直接使用

`dist/` 中有两个 dylib，按注入目标选择；也可以直接从 [Releases](https://github.com/CosmkZ/Il2CppResolver-iOS/releases/tag/v1.0.0) 下载预编译产物：

| 文件 | 平台 / 架构 | 最低系统 | 用途 | SHA-256 |
|------|-------------|----------|------|---------|
| `dist/Il2CppDumper.dylib` | Mac Catalyst（`LC_BUILD_VERSION platform=6`），arm64 | iOS 14.0 / macOS 11+ | **PlayCover 4.x（Apple Silicon Mac）** | `29ef3b0b16ccc2b89c4a1312ff312d082e1bd192dba5f706f5aa95cb92d98e52` |
| `dist/Il2CppDumper_iOS.dylib` | iOS device（`platform=2`），arm64 | iOS 14.0 | 越狱 / TrollFools / ESign / 重签名安装 | `ef7ac7e606fa07b58c0010b8189ff42203becd53bacb39889c80d3bebbb5acf4` |

共同属性：

- 安装名 `@executable_path/Frameworks/Il2CppDumper.dylib`
- 只依赖系统库 Foundation / UIKit / libobjc / libc++ / libSystem / CoreFoundation，不含 Theos / Substitute / Substrate 依赖
- 已用 `codesign --force --sign -` 做 ad-hoc 签名；PlayCover 注入时还会再签一次
- 使用经典 `__mod_init_func`（`-Wl,-no_fixup_chains`），不依赖 iOS 16+ 的 `__init_offsets`

### 1. PlayCover（推荐，Mac Catalyst）

1. 完全退出目标游戏（PlayCover 里停止运行）。
2. 在 PlayCover 中右键游戏 → **Inject Dylib…** → 选择 `dist/Il2CppDumper.dylib`。
   PlayCover 会把它复制到 `PlayTools/UserPlugins/<bundle-id>/` 和游戏包内的 `Frameworks/UserPlugins/`，并自动重签。
3. 启动游戏，等待 **40–60 秒**（默认启动稳定等待 15 秒 + CF 约 24 秒完成 dump）。
4. 读取结果：

```text
~/Library/Containers/<bundle-id>/Data/Documents/Il2CppSDK/
```

CF Mobile 对应：

```text
~/Library/Containers/com.tencent.tmgp.cf/Data/Documents/Il2CppSDK/
```

5. 检查 `dump.log` 最后一行是否为 `SDK dump finished ... errors=0`。

手动注入等价命令（如果不用 PlayCover 的 Inject Dylib 按钮）：

```bash
APP="$HOME/Library/Containers/io.playcover.PlayCover/Applications/<bundle-id>.app"
mkdir -p "$APP/Frameworks/UserPlugins"
cp dist/Il2CppDumper.dylib "$APP/Frameworks/UserPlugins/Il2CppDumper.dylib"
codesign --force --sign - "$APP/Frameworks/UserPlugins/Il2CppDumper.dylib"
codesign --force --sign - --deep --preserve-metadata=entitlements "$APP"
```

> PlayCover 内的游戏和 PlayTools 都是 Mac Catalyst。**必须用 `dist/Il2CppDumper.dylib`（platform 6）**；`Il2CppDumper_iOS.dylib` 是 platform 2，直接放进 `UserPlugins` 会被 dyld 拒绝。

### 2. iOS 设备

- **TrollFools**：选择目标游戏 → 注入 → 添加 `dist/Il2CppDumper_iOS.dylib` → 注入并启动。
- **ESign / 轻松签 / Sideloadly**：把 dylib 加到 App 的 `Frameworks/`，load path 填 `@executable_path/Frameworks/Il2CppDumper.dylib`，重签名安装。
- 越狱设备：拷到 `Game.app/Frameworks/`，给主二进制或 `UnityFramework` 添加同名 `LC_LOAD_DYLIB`。

输出在对应 App 沙盒的 `Documents/Il2CppSDK/`。最终版 iOS 产物已完成编译、链接、签名与 `platform=2` 静态校验；本机没有越狱设备，真机注入这一项未运行。

### 3. 已导出的实测 SDK

实测产物 `dist/CF_Il2CppSDK.zip`（33 MB，解压 304 MB，95 个文件）是最终版 `dist/Il2CppDumper.dylib` 在 CF Mobile 克隆副本中跑出的完整结果，解压后为 `Il2CppSDK/dump.cs`、`script.json`、`il2cpp.h`、`Assembly/`（85 个）等。其中 `script.json` 133 MB、`dump.cs` 72 MB，单文件超过 GitHub 100 MB 上限，且内容为具体游戏运行产物，因此**未提交到本仓库**，仅保留在实测机器本地；按下方「构建」或「运行流程」在你自己的环境中注入后即可得到同类产物。

---

## 二、输出文件

```text
<Documents>/Il2CppSDK/
├── dump.cs              # 全部类/字段/属性/方法 + RVA/VA + 字段偏移
├── Assembly/*.cs        # 按镜像拆分的 dump.cs（每个 image 一个 .cs）
├── script.json          # IDA/Ghidra：ScriptMethod（Name/Signature/TypeSignature）、Addresses
├── il2cpp.h             # 运行期结构体 + 每个类的精确实例/静态字段布局（按运行期 offset 生成）
├── ida_py3.py           # IDA 导入脚本（导入 script.json + il2cpp.h）
├── stringliteral.json   # 运行期 API 不暴露字面量表，输出 []
├── StaticClasses.h      # 生成的类查询函数：StaticClasses::Namespace_Class()
├── TypeInfos.h          # 扫描 __DATA 得到的 <Namespace>_<Class>_TypeInfo 槽位 RVA
└── dump.log             # 运行日志与统计
```

`dump.cs` 示例（真实 CF 产物）：

```csharp
// Namespace: 
public sealed class AkSegmentInfo : System.IDisposable
{
	// Fields
	private IntPtr swigCPtr; // 0x10
	protected bool swigCMemOwn; // 0x18

	// Methods

	// RVA: 0x4e61c98 VA: 0x14e661c98
	internal void .ctor(IntPtr cPtr, bool cMemoryOwn) { }
}
```

`script.json` 中每条方法带 `Name`、`Signature`、`TypeSignature`、`Address`；`Addresses` 是去重后的 RVA 列表。`il2cpp.h` 用 `instance_size` / `value_size` 与相邻字段 offset 差值生成带填充的结构体，字段类型识别不出来的位置用等长字节数组占位，不会猜错大小。

---

## 三、运行流程与环境变量

`Loader.mm` 的 `__attribute__((constructor))` 在后台线程执行：

1. 检查进程里是否存在 `UnityFramework.framework/UnityFramework` 或 `il2cpp_*` 导出，非 Unity App 直接退出。
2. 调用 `Il2CppResolver::Init("UnityFramework")` 解析导出并等待 `il2cpp_domain_get() != nullptr` 且 `il2cpp_init` 完成；之后 `il2cpp_thread_attach`。
3. 等待 `IL2CPP_SDK_SETTLE_SECONDS` 秒（默认 **15**），避开启动阶段的引擎初始化。
4. 调 `SdkDump::Run()` dump 到 `Documents/Il2CppSDK/`，默认对每个 image 同时写 `dump.cs` 和 `Assembly/<image>.cs`。

环境变量：

| 变量 | 默认值 | 说明 |
|------|--------|------|
| `IL2CPP_SDK_SETTLE_SECONDS` | `15` | IL2CPP 就绪后到开始 dump 的等待秒数，范围 `0–300`；要更快出结果可在 `Loader.mm` 把默认值调小后重编译 |
| `IL2CPP_SDK_DUMP_DIR` | `<Documents>/Il2CppSDK` | 自定义输出目录 |
| `IL2CPP_SDK_DEBUG` | 未设置 | 设为 `1` 输出更详细的 `os_log` |
| `IL2CPP_SDK_FORCE_WAIT` | 未设置 | 设为 `1` 时，即使没看到 `UnityFramework` 也继续等待（主二进制集成 IL2CPP 的旧构建） |
| `IL2CPP_SDK_AUTODUMP` | 未设置 | 仅用于集成到其他 tweak 时：`Init()` 成功后自动 `DumpSDK()` |

日志：

- Console.app / `log stream` 过滤 `Il2CppResolver` 或 `PlayTools`，能看到 `[PlayTools] Loaded user plugin Il2CppDumper.dylib`、`[Il2CppResolver] loader started ...`、`[Il2CppResolver] IL2CPP ready ...`、`[Il2CppResolver] SDK dump finished: ...`。
- 目录内 `dump.log` 记录每一步；失败原因也写在这里。

---

## 四、构建

### 方式 A：Xcode 工程（已实测）

直接用 Xcode 打开 `Il2CppDumper.xcodeproj`，Scheme 选 `Il2CppDumper`：

- 目标选 **My Mac (Mac Catalyst)** → `Cmd+B` → 产出 `build/Release-maccatalyst/Il2CppDumper.dylib`
- 目标选 **Any iOS Device** → `Cmd+B` → 产出 `build/Release-iphoneos/Il2CppDumper.dylib`

命令行：

```bash
cd Il2CppResolver-iOS   # 仓库根目录

# Mac Catalyst（PlayCover）
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
xcodebuild -project Il2CppDumper.xcodeproj -scheme Il2CppDumper \
  -configuration Release \
  -destination 'platform=macOS,variant=Mac Catalyst' \
  -derivedDataPath build/DerivedData build

# iOS device
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
xcodebuild -project Il2CppDumper.xcodeproj -scheme Il2CppDumper \
  -configuration Release -sdk iphoneos \
  -derivedDataPath build/DerivedData build
```

说明：

- 本机验证环境为 Xcode 26.2（`MacOSX26.2.sdk` / `iPhoneOS26.2.sdk`），`MACOSX_DEPLOYMENT_TARGET` 自动对应 Catalyst `minos 14.0`。
- Xcode 26 不允许 iphoneos 目标用 `CODE_SIGNING_ALLOWED=YES` 做 ad-hoc 签名；工程设置 `CODE_SIGNING_ALLOWED=NO`，由 post-build script 对产物执行 `codesign --force --sign -`。Catalyst 同样走该脚本。
- 修改 `project.yml` 后运行 `xcodegen generate` 重新生成工程（本机 xcodegen 2.46.0）。
- 工程默认 `SYMROOT=$(PROJECT_DIR)/build`，产物在 `build/Release-*/`。

### 方式 B：一键脚本（不依赖 Xcode 工程）

```bash
./scripts/build_dylib.sh                 # Catalyst -> dist/Il2CppDumper.dylib
./scripts/build_dylib.sh ios             # iOS     -> dist/Il2CppDumper_iOS.dylib
./scripts/build_dylib.sh both            # 两个都编
./scripts/build_dylib.sh catalyst /tmp/out
MIN_IOS=15.0 ./scripts/build_dylib.sh
```

脚本自动查找 macOS SDK（带 `System/iOSSupport`）与 iPhoneOS SDK，编译后用 `codesign --force --sign -` 签名，并强制校验 `LC_BUILD_VERSION platform`（Catalyst 必须是 6，iOS 必须是 2），同时打印 `file / otool -L / LC_BUILD_VERSION / sha256`。脚本输出与 Xcode 输出源码相同，但链接元数据/兼容版本略有差异，所以 SHA-256 不同；`dist/` 里放的是经过真实游戏验证的 Xcode 产物。

### 方式 C：Theos

`Makefile`、`control`、`Il2CppDumper.plist` 仍然保留，`Makefile` 会自动把 `/Applications/Xcode.app/Contents/Developer` 加入 `THEOS_PLATFORM_SDK_ROOT` 以避开过旧的 Theos 自带 SDK。本版最终交付与验证走的是 Xcode / `build_dylib.sh`，不随包附带 `.deb`。

---

## 五、关键实现与修复

### 1. 真实游戏崩溃根因：`il2cpp_type_get_name`

在 CF Mobile（Unity 2022 iOS，PlayCover）上，dumper 早期版本每处理一个类型就调用一次 `il2cpp_type_get_name`。游戏在 dump 到 `Assembly-CSharp` 约 4 MB（`AkSegmentInfo` 附近）时稳定崩溃；关闭该调用、其余调用保持开启后，同一 dump 完整跑完且进程存活。堆损坏来自 `il2cpp_type_get_name`（不是 `il2cpp_field_static_get_value`，也不是未释放返回 buffer）。

最终实现：

- **默认完全不调用 `il2cpp_type_get_name`**，也不调用 `il2cpp_free` 去释放任何类型名字符串。
- 类型名统一走 `il2cpp_class_from_il2cpp_type` → `il2cpp_class_get_name` / `il2cpp_class_get_namespace`，再补 `ExpandGenericArity` 与 `NormalizeTypeName`。
- 嵌套类沿 `il2cpp_class_get_declaring_type` 递归拼出完整声明名（`Outer.Inner`），不会只剩 `Inner`。
- `SdkApi_t` 中保留 `TypeGetName` 字段，但 `ResolveApi` 不再解析它，`TypeResolver::NameOf` 不再调用它；不要为了“更完整的泛型名”重新打开。

代价：泛型实参不展开。字段/参数类型中 `List<int>` 这类实例显示为 `System.Collections.Generic.List<T0>`（泛型定义 `List`1` 本身的类型参数命名为 `T0`、`T1`…）；数组（`Finger[]`）、指针、`ref/out`、嵌套类仍正确。

### 2. 其他修复

| 模块 | 修复内容 |
|------|----------|
| `Dumping/DumpSDK.mm` | 新写约 2,500 行运行时 dumper：完全基于导出的 `il2cpp_*` C API；支持 Image→Class→字段/方法/属性/事件枚举；`dump.cs`、`Assembly/*.cs`、`script.json`、`il2cpp.h`、`StaticClasses.h`、`TypeInfos.h`、`ida_py3.py`、`stringliteral.json`、`dump.log` |
| `Dumping/SdkApi.h` | 约 60 个 `il2cpp_*` 导出函数表，核心导出必需、可选导出缺失时降级 |
| `Resolver.mm` | 修复 ROT 导出（明文、标准 Caesar ROT、历史 off-by-one ROT 自动探测）；`Init("auto")` 自动定位 UnityFramework 或主二进制；`domain` 非空与 `il2cpp_thread_attach`；导出函数缓存与快速重试路径，避免 PlayCover 下每 500 ms 重复 dlsym 卡启动；`ResolveExport` 供 dumper 解析可选导出 |
| `Loader.mm` | 独立注入入口：等待 Unity 镜像、后台线程、`Init` 重试、15 秒 startup settle、失败重试、输出目录解析、日志；非 Unity App 安静退出 |
| `Globals.h` | `UnityFramework` 改为 `inline` 单例，修复多个编译单元各自一份导致 RVA 基址为空的问题；新增 `Globals.ModuleBase` |
| `Utils/Memory.h` | `GetBaseAddress()` 改为 Mach-O header 地址；`GetOffset/GetAddress` 据此算 RVA；`Read` 零初始化 |
| `Utils/StringUtils.h` | 指针/长度保护 |
| `Runtime/Class.mm`、`Runtime/Image.h` | 镜像名匹配兼容 `Assembly-CSharp` 与 `Assembly-CSharp.dll`；参数名匹配走 API；`FindByFullName`；空指针保护 |
| `Data/Il2Cpp.h` | 修复 Unity 2022.3 的 `Il2CppClass` / `Il2CppType` 内嵌布局与 `ClassFromType` 限定；SDK dumper 本身不依赖该宏 |
| `Unity/Component.h/.mm` | `namespace Component` 改名 `UnityComponent`，避免 Mac Catalyst / macOS CarbonCore 的 `Component` typedef 冲突 |
| `StaticClasses.h` | 更新为使用 `UnityClass::FindByFullName` 的缓存查询模板 |
| `Makefile` / `control` / `Il2CppDumper.plist` | 补齐 Theos 独立 tweak 构建与注入过滤（默认 `com.apple.UIKit`，Loader 自动跳过非 Unity App） |
| `Tests/host_mock/` | macOS 宿主端端到端测试：Mock IL2CPP 运行时 + 26 个类，校验全部输出、生成头文件编译与运行时查询 |

---

## 六、实测结果

### 1. 真实游戏（PlayCover 4.0.0，CF Mobile / Unity 2022 iOS，【已验证】）

测试方式：把已安装的 CF 游戏用 APFS 克隆到 `/tmp/Il2CppTest.app`，bundle id 改为 `com.asura.il2cppdumptest`，按 PlayCover 的 `UserPlugins` 机制注入 `build/Release-maccatalyst/Il2CppDumper.dylib` 并重签，`open` 启动。**没有在交付测试中启动或修改你原 bundle id 的游戏**；测试结束后原 App 已恢复为无 `UserPlugins`、可 `codesign --verify --deep --strict` 的干净状态。

最终版（`dist/Il2CppDumper.dylib`，SHA-256 `29ef3b0b...`）实测日志：

```text
[INFO] Il2CppResolver SDK dump starting. output=.../Documents/Il2CppSDK
[INFO] Module base: 0x16f408000 (haveBase=1), type_names=class_from_type fallback
[INFO] Enumerating assemblies/classes via il2cpp_* API...
[INFO] Found 85 images, 49309 classes.
...
[INFO] script.json: 446589 methods, 433346 unique addresses.
[INFO] il2cpp.h written.
[INFO] StaticClasses.h: 49309 class getters.
[INFO] TypeInfos.h: matched 2008 / 49309 classes in __DATA.
[INFO] SDK dump finished: images=85 classes=49309 fields=343712 methods=447805 properties=59756 events=0 scriptMethods=446589 typeInfos=2008 staticClasses=49309 errors=0
```

- dump 结束后进程仍在运行；之后测试脚本主动 exec kill。
- 产物：308 MB，`dump.cs` 72,286,626 字节（49,309 个 `// Namespace:` 类头、446,589 条 `// RVA: 0x` 方法行）、`script.json` 133,233,968 字节、`il2cpp.h` 18,360,396 字节、`Assembly/` 85 个、`StaticClasses.h` 49,309 个类 getter、`TypeInfos.h` 2,008 个匹配槽位。
- `events=0`：该游戏的 `UnityFramework` 没有导出 `il2cpp_event_get_name` / `_add_method` / `_remove_method` / `_raise_method`（已用 `dyld_info -exports` 核对 4 个全部缺失）；dumper 在枚举时跳过事件，不影响其他产物。
- `TypeInfos.h` 只覆盖在 `__DATA*` 中被扫描到的类指针（本次 2,008 / 49,309）；不是所有类都有静态 `TypeInfo` 槽位。

### 2. Host Mock 测试（【已验证】）

```bash
cd Tests/host_mock && ./run.sh
```

7 项检查全部通过，覆盖：4 个镜像、26 个类（接口、枚举、值类型、嵌套类 `Outer.Inner`、泛型定义 `Box`1` / `List`1`、跨程序集）、28 个字段、14 个方法、属性和事件、`script.json` 的 13 条方法 / 8 个地址、`il2cpp.h` 的 C/C++ 编译与 `static_assert` 布局、`StaticClasses.h` 运行时查询、`TypeInfos.h` 4 个槽位逐一读取验证、`Assembly/*.cs` 一致性、`ida_py3.py` 语法、`stringliteral.json == []`。最终输出：`[7/7] All host tests passed.`

### 3. 产物静态校验（【已验证】）

```text
dist/Il2CppDumper.dylib
  Mach-O 64-bit dynamically linked shared library arm64
  LC_BUILD_VERSION platform 6, minos 14.0, sdk 26.2
  ID: adhoc, Signature=adhoc
  @executable_path/Frameworks/Il2CppDumper.dylib

dist/Il2CppDumper_iOS.dylib
  Mach-O 64-bit dynamically linked shared library arm64
  LC_BUILD_VERSION platform 2, minos 14.0, sdk 26.2
  ID: adhoc, Signature=adhoc
```

两者 `otool -L` 只列系统 Foundation / UIKit / libobjc / libc++ / libSystem / CoreFoundation；Catalyst 版链接 `/System/iOSSupport/System/Library/Frameworks/UIKit.framework`。

### 4. 未覆盖项

- `dist/Il2CppDumper_iOS.dylib` 的真机注入与运行未实测（只有交叉编译、签名和静态校验）；PlayCover 的 Catalyst 版已实测。
- 未测试其他 Unity 版本 / 其他游戏；上述 `il2cpp_type_get_name` 崩溃和事件导出缺失是 CF 这个 Unity 2022 包的具体表现。dumper 对 2018.3+ 的类枚举、可选导出缺失做了降级，但其它包需要实跑确认。

---

## 七、已知限制

- **不生成 `DummyDll/`**（.NET 程序集）。用 `dump.cs` 或 `il2cpp.h`。
- **`stringliteral.json` 为空**：`il2cpp_*` 运行时 API 不暴露 string literal 表；`const string` 字段值仍写入 `dump.cs`。
- **事件依赖 `il2cpp_event_get_*` 导出**；CF 的 `UnityFramework` 缺这 4 个导出，所以 `events=0`。
- **不生成 CustomAttribute**；`[Serializable]` 与 ECMA 访问/静态/抽象/密封/接口/枚举/结构体修饰符会输出。
- **泛型**：只枚举镜像类清单里的类型定义；泛型实例类（如 `List<int>` 的闭合类）和 MethodSpec 不单独展开。类型名走 class API 兜底，字段里的泛型实参不展开为真实参数（显示 `List<T0>`），泛型形参名用 `T0/T1…`。
- **`TypeInfos.h`** 取扫描顺序中首个等于该类指针的槽位；可能不是编译器规范的 `X_TypeInfo` 符号，但读取值一定是同一个 `Il2CppClass*`。只覆盖 `__DATA*` 中被扫描到的类。
- **显式布局/union 字段**：`il2cpp.h` 对重叠 offset 字段只写注释，不强行排布。
- **Unity < 2018.3**：若既无 `il2cpp_image_get_class*` 又无 `il2cpp_class_for_each`，在 `dump.log` 记录原因并返回失败。
- **方法指针**：只读 `MethodInfo::methodPointer`（所有 il2cpp 版本首字段）；缺失（抽象/开放泛型/部分拼接方法）时 RVA 输出 `-1`，不写入 `script.json`。
- **架构**：仅 arm64 设备 / Apple Silicon Mac；不含 x86_64 切片。

---

## 八、排错

| 现象 | 处理 |
|------|------|
| PlayCover 启动后立刻退出 / crash report 出现 `LC_BUILD_VERSION` 或 dyld 加载错误 | 用了 iOS 版 dylib。改用 `dist/Il2CppDumper.dylib`（platform 6），并确认 PlayCover 注入的是它 |
| 注入后没有 `Il2CppSDK` 目录 | 先确认 Console 有 `[PlayTools] Loaded user plugin Il2CppDumper.dylib` 和 `[Il2CppResolver] loader started (bundle=...)`；再等 40–60 秒；输出在 `~/Library/Containers/<bundle-id>/Data/Documents/Il2CppSDK/`，不是游戏 `.app` 目录 |
| 完全没有 `[PlayTools]` / `[Il2CppResolver]` 日志 | dylib 未被加载：检查 PlayCover 的注入列表、`<app>/Frameworks/UserPlugins/Il2CppDumper.dylib` 是否存在、App 是否重签成功 |
| 日志停在 `IL2CPP domain is not initialized yet` | 正常启动阶段；`Loader.mm` 会每 500 ms 重试，最多 60 秒 |
| 非 Unity App 没输出 | 正常：`Loader.mm` 发现没有 UnityFramework / `il2cpp_*` 会直接退出 |
| dump 到一半进程崩溃 | 看 `~/Library/Logs/DiagnosticReports/cf-*.ips` 的触发线程；确认用的是不是本版 dylib（`strings dist/Il2CppDumper.dylib \| grep -c il2cpp_type_get_name` 应为 0），且没有自己重新打开 `il2cpp_type_get_name` |
| `ResolveApi: missing required export ...` | 设 `IL2CPP_SDK_DEBUG=1` 看缺失符号；确认游戏导出该 `il2cpp_*` 或使用 ROT 混淆（`Init` 会自动探测） |
| `dump.cs` 为空 / `Found 0 images` | 看 `dump.log` 的 `Found N images` / `Dump image` 行；确认 `il2cpp_image_get_class_count` 非零 |
| 输出目录想换位置 | 设 `IL2CPP_SDK_DUMP_DIR=/自定义路径`；PlayCover 启动时可尝试在 shell 里先 export 再 `open`，否则修改 `Loader.mm` 的 `ResolveOutputDirectory()` 重编译 |

---

## 九、仓库结构

```text
.
├── dist/
│   ├── Il2CppDumper.dylib            # Mac Catalyst，PlayCover 用（已实测）
│   ├── Il2CppDumper.dylib.sha256
│   ├── Il2CppDumper_iOS.dylib        # iOS device 用
│   ├── Il2CppDumper_iOS.dylib.sha256
│   └── Il2CppDumper-PlayCover.zip    # 上面的 Catalyst dylib + PLAYCOVER.txt
├── Dumping/
│   ├── SdkApi.h                      # il2cpp_* 导出表
│   ├── DumpSDK.h / DumpSDK.mm        # 完整 SDK dumper
│   ├── Il2CppConstants.h             # ECMA-335 flags
│   ├── DumpTypeInfo.h / DumpUnityClass.h  # 旧接口兼容包装
│   └── Helpers.h
├── Resolver.h / Resolver.mm          # 导出解析、ROT、Init、DumpSDK
├── Loader.mm                         # 注入入口（constructor）
├── Globals.h / Defines.h / StaticClasses.h
├── Runtime/ Math/ Unity/ Data/ Utils/
├── project.yml                       # XcodeGen 配置（iOS + Mac Catalyst 同 target）
├── Il2CppDumper.xcodeproj            # Xcode 工程
├── scripts/build_dylib.sh            # 命令行编译（catalyst / ios / both）
├── Makefile / control / Il2CppDumper.plist
├── Tests/host_mock/                  # macOS 宿主端端到端测试
├── .gitignore
└── README.md
```

`dist/Il2CppSDK/` 与 `dist/CF_Il2CppSDK.zip` 为运行时生成的游戏 SDK dump，已写入 `.gitignore`，不入库。

参考的上游与实现：

- [Aethereux/Il2CppResolver-iOS](https://github.com/Aethereux/Il2CppResolver-iOS)（本仓库上游 `7cac12c`）
- [Perfare/Zygisk-Il2CppDumper](https://github.com/Perfare/Zygisk-Il2CppDumper)（运行时 API dumper 的枚举与 `dump.cs` / `script.json` 结构）
- [Perfare/Il2CppDumper](https://github.com/Perfare/Il2CppDumper)（`il2cpp.h` 与 `script.json` 格式）
- [Leeksov/Il2cppDumper-iOS](https://github.com/Leeksov/Il2cppDumper-iOS)、[KYoiRyi/IL2CPP-Dumper-iOS](https://github.com/KYoiRyi/IL2CPP-Dumper-iOS)（API 绑定清单与属性/RVA 解析参考）
