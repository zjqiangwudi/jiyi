<div align="center">
  <img src="assets/brand/jiyi-icon.svg" width="88" alt="迹忆图标">
  <h1>迹忆 · Jiyi</h1>
  <p><strong>把走过的路，和路上的一刻放在一起。</strong></p>
  <p>面向熟人小圈子的自托管 Android 徒步记录与照片手记：本地记录轨迹与沿途瞬间，私密备份到自己的电脑或 NAS，再按需选择内容分享给朋友。</p>
  <p>
    <img src="https://img.shields.io/badge/version-1.0.0-406647" alt="Version 1.0.0">
    <img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT License">
    <img src="https://img.shields.io/badge/client-Flutter%20%7C%20Android%207.0%2B-3ddc84" alt="Android 7.0+">
    <img src="https://img.shields.io/badge/server-Python%203.11%2B%20%7C%20Docker-3776ab" alt="Python / Docker">
  </p>
  <p>
    <a href="https://github.com/zjqiangwudi/jiyi/releases">下载安装包 (Releases)</a> ·
    <a href="#宣传短片预览">宣传短片</a> ·
    <a href="#界面预览">界面预览</a> ·
    <a href="#核心功能">核心功能</a> ·
    <a href="#外部密钥与第三方服务配置">外部密钥配置</a> ·
    <a href="#快速开始同一-wi-fi-跑通">快速开始</a> ·
    <a href="#数据与隐私边界">数据与隐私边界</a> ·
    <a href="#构建签名与开发测试">构建与测试</a>
  </p>
</div>

> **项目状态**：当前版本为 **Android `1.0.0` / 电脑与 NAS 服务 `1.0.0`**。项目**不提供官方托管社区、不内置任何作者个人 API Key、也没有上架应用商店**；每位部署者使用自己的服务器与第三方服务凭据，数据留在自己的设备上。最新预编译 APK 与服务端包可直接前往 [GitHub Releases](https://github.com/zjqiangwudi/jiyi/releases) 下载。

---

## 宣传短片预览

<div align="center">
  <img src="docs/images/promo-preview.gif" width="760" alt="迹忆 v1.0 开源宣传短片精华预览">
  <br>
  <sub>徒步轨迹记录 · 沿途照片地图 · 本地电脑 / NAS 私有云端照片墙 · 三层隐私隔离 · 三步快速部署（画面风景均为演示素材）</sub>
</div>

---

## 界面预览

> 以下预览图均基于项目自绘示意插图与演示数据生成，不包含个人实景与真实密钥。

<table>
  <tr>
    <td align="center" width="33%">
      <img src="docs/images/android-home.png" alt="Android 地图首页与照片打卡" height="360"><br>
      <sub><b>Android 首页</b>：轨迹、照片缩略图与一键开走</sub>
    </td>
    <td align="center" width="33%">
      <img src="docs/images/android-gallery.png" alt="Android 路线收藏与双列视图" height="360"><br>
      <sub><b>足迹与收藏</b>：单列／双列／卡片切换与搜索</sub>
    </td>
    <td align="center" width="33%">
      <img src="docs/images/web-dashboard.png" alt="电脑与 NAS 网页后台" height="220"><br>
      <sub><b>电脑／NAS 后台</b>：原始备份、发现与分享独立管理</sub>
    </td>
  </tr>
  <tr>
    <td align="center" colspan="1">
      <img src="docs/images/web-share-options.png" alt="选择性分享与起终点隐藏" height="240"><br>
      <sub><b>精细分享</b>：勾选公开打卡、默认隐藏起终点 100 米</sub>
    </td>
    <td align="center" colspan="2">
      <img src="docs/images/web-service-config.png" alt="后台外部密钥服务配置" height="240"><br>
      <sub><b>外部密钥配置</b>：高德网页地图与 DeepSeek 均在后台外填，脱敏保存且免重启生效</sub>
    </td>
  </tr>
</table>

---

## 核心功能

### Android 客户端（Flutter + Kotlin 原生）
- **徒步轨迹记录**：前台通知常驻显示里程与计时；记录完整分段轨迹、平均速度、定位精度与原始 **WGS84** 坐标（显示转换不回写原始轨迹）；支持暂停／继续、1.5 秒长按防误触结束与自定义路线名。
- **沿途记一刻**：单次打卡支持最多 9 张照片与文字笔记，自动保存可用的经纬度、海拔与定位精度；支持独立瞬间记录（无需开启徒步）。
- **照片地图交互**：支持将地图上的照片收起为序号圆点或点按展开；长按照片后上下滑动即可按序浏览沿途每一刻，并附带系统触觉反馈。
- **参考路线跟走**：支持沿参考路线正向、反向或环线跟走（仅作参考辅助，真实路况与安全需自行判断）。
- **足迹、收藏与小圈子**：支持单列／双列／滑动卡片浏览、关键词搜索与批量管理；邀请码加入圈子，按需发布精选副本到「发现」，支持账号级云端收藏同步、评论、楼层回复及路线更新记录。
- **桌面小组件与快捷入口**：提供「开始徒步」「记一刻」「圈内发现轮播」桌面小组件及应用图标长按快捷方式。
- **可选 AI 游记整理**：手动勾选愿意发送的打卡文字并二次确认后，通过自有服务端调用 DeepSeek 整理标题与手记草稿，预览满意后再保存。

### 电脑／NAS 自托管服务端（FastAPI + SQLite）
- **私有备份与多端恢复**：支持手机大文件分片断点续传、登录自动补齐缺失备份（保留本机未同步修改），以及备份删除与未引用孤儿媒体自动回收。
- **独立权限的圈子发现与 H5 分享**：完整备份默认仅本人可见；发布到圈内发现或生成可过期／可随时关闭的 H5 分享链接均生成独立裁剪副本，公开图片自动剥离 EXIF 信息。
- **视频转码与 GPX 导出**：网页端支持为路线附加 MP4/MOV 视频（单文件最高 250 MB，安装 FFmpeg 后自动剥离元数据并生成最长 10 分钟的网页预览版）；支持导出标准 GPX 1.1 轨迹文件。
- **成员管理与账号安全**：首次启动通过本地一次性 `首次设置码.txt` 创建管理员；支持 7 天一次性邀请码、成员停用／密码重置、用户自助修改密码、踢出其他设备会话，以及反向代理感知的登录失败限流。

### 整体架构与密钥隔离

```mermaid
flowchart LR
    subgraph Phone["Android 手机（本地优先）"]
        App["迹忆 App (Flutter + Kotlin)"]
        GPS["系统 LocationManager\n(原始 WGS84 轨迹)"]
        AndroidKey["App 内「地图配置」\nAndroid 高德 Key (仅存本机)"]
        GPS --> App
        AndroidKey -.-> App
    end

    subgraph Server["自有电脑 / NAS (desktop_server :8788)"]
        API["FastAPI 服务 + 网页后台"]
        DB["SQLite + media/\n(私有数据目录)"]
        Cfg["data/private-config.json\n或 .env（外部填写密钥）"]
        API --> DB
        Cfg -.-> API
    end

    subgraph External["外部第三方服务（部署者自行申请）"]
        AMapSDK["高德 Android SDK"]
        AMapWeb["高德 Web JS API\n(安全密钥仅由服务端代理转发)"]
        DeepSeek["DeepSeek API\n(可选，仅发确认后的纯文字)"]
    end

    Viewer["朋友浏览器\n(免登录打开 H5 分享链接)"]

    App -- "局域网 HTTP / 外网 HTTPS" --> API
    App -- "底图渲染" --> AMapSDK
    API -- "受限代理 /maps/.../_AMapService" --> AMapWeb
    API -- "可选文本整理" --> DeepSeek
    Viewer -- "GET /r/{share_id}" --> API
```

---

## 外部密钥与第三方服务配置

> **重要声明**：本开源仓库**已彻底清除所有真实 API Key、安全密钥、`.env`、签名证书与私人测试数据**，所有第三方接口均保留外部配置入口。**代码开源不等于高德地图或 AI 服务免费**，请每位部署者自行申请自己的凭据，并遵守对应服务商的使用条款、授权范围与计费规则。

| 服务 / 配置项 | 填写位置 | 是否必须 | 说明与注意事项 |
| --- | --- | --- | --- |
| **Android 高德地图 Key** | App 内 **「我的 → 地图配置」** | 仅真实底图需要（不填可正常使用离线轨迹简图） | 需申请 **Android 平台** Key；直接在 App 的「地图配置」页复制当前 APK 的 `PackageName` 和签名 `SHA1` 填入高德控制台。仅存于手机本地，修改后重启 App 生效。 |
| **高德网页地图 Key & 安全密钥** | 网页后台 **「服务配置」**（推荐，免重启）<br>或 `.env`：`AMAP_WEB_KEY`、`AMAP_WEB_SECURITY_CODE` | 仅电脑后台／H5 真实底图需要 | 需申请 **Web端（JS API）** Key 及对应安全密钥（**注意：不是 Web 服务 Key，也与 Android Key 不通用**）。安全密钥仅保存在服务端并通过代理注入，不暴露到浏览器前端。 |
| **DeepSeek API Key & 模型** | 网页后台 **「服务配置」**（推荐，免重启）<br>或 `.env`：`DEEPSEEK_API_KEY`、`DEEPSEEK_MODEL` | **完全可选**（仅 AI 游记草稿使用） | 默认模型 `deepseek-flash`；仅在用户主动勾选文字并确认后由服务端发起请求，不发送照片和坐标。默认限流：单账号 5 次/小时、全圈 30 次/小时。 |
| **外网公开 HTTPS 地址** | 网页后台 **「服务配置 → 外网入口」**（推荐，免重启）<br>或 `.env`：`JIYI_PUBLIC_URL` | **可选**（仅外网同步与外网 H5 需要） | 必须为完整 `https://域名`（不含路径）。如部署在 Nginx / Caddy / Cloudflare Tunnel 之后，可在 `.env` 将 `JIYI_TRUST_PROXY=1` 打开以按真实客户端 IP 限流。 |

### 配置优先级说明
- 管理员在网页后台 **「服务配置」** 保存的配置写入数据目录的 `private-config.json`（权限 `0600`），**立即生效且优先级高于 `.env` 环境变量**。
- 已保存的密钥在页面与接口中均做脱敏展示（如 `aaa***aaa`），不会回传完整明文。

---

## 快速开始：同一 Wi-Fi 跑通

建议先在家庭局域网内跑通完整闭环，再按需配置外网 HTTPS 转发。

### 第 1 步：启动电脑／NAS 服务端

#### 方式 A：Docker Compose（推荐，适用于 NAS / Linux / Windows / macOS）

```sh
# 1. 复制环境变量模板（不要提交填写真实信息的 .env）
cp .env.example .env
# Windows PowerShell 可用: Copy-Item .env.example .env

# 2. 编辑 .env，至少填写：
#    JIYI_DATA_DIR=/你的私人持久化数据目录（如 NAS 共享文件夹绝对路径）
#    JIYI_LAN_URL=http://你的电脑或NAS局域网IP:8788
#    （高德网页 Key 与 DeepSeek Key 可留空，启动后在后台网页界面填写）

# 3. 构建并启动服务
docker compose up -d --build
```

#### 方式 B：Windows 免 Docker 直接运行

1. 安装 **Python 3.11+**（勾选 Add to PATH）。
2. 双击根目录 `启动电脑存储.cmd`（会自动在 `.local/pc-venv` 创建虚拟环境、安装依赖并打开浏览器）。
3. 如需在 Windows 上支持网页端视频转码，自行安装 `ffmpeg` 并加入系统 `PATH`。

#### 方式 C：Linux / macOS 手动 Python 启动

```sh
python3 -m venv .venv
source .venv/bin/activate
python -m pip install -r desktop_server/requirements-lock.txt
python -m desktop_server.app \
  --host 0.0.0.0 \
  --port 8788 \
  --data-dir /path/to/private-jiyi-data \
  --lan-url http://192.168.1.8:8788
```

### 第 2 步：初始化管理员并填写外部密钥

1. 在电脑浏览器打开 `http://你的IP:8788`（本机运行可打开 `http://127.0.0.1:8788`）。
2. 到你配置的数据目录中打开一次性文件 **`首次设置码.txt`**，复制设置码到网页并创建管理员账号（创建完成后该文件会自动删除，**切勿公开或泄露设置码**）。
3. 登录后进入顶部 **「服务配置」** 标签页：
   - 填写你的高德 **Web端（JS API）Key** 和 **安全密钥**；
   - 如需 AI 游记草稿，填写 **DeepSeek API Key** 与模型名；
   - 如已有外网 HTTPS 入口，可一并填写公开地址。
4. 如需邀请朋友加入小圈子，在 **「成员与存储」** 中生成 7 天有效的一次性邀请码。

### 第 3 步：构建并安装 Android App

请按下方 [构建、签名与开发测试](#构建签名与开发测试) 编译安装 APK，然后在手机上：

1. 进入 **「我的 → 地图配置」**，点击「复制申请信息」获取包名与 SHA1，到高德开放平台申请 Android Key 后填回此页，重启 App 生效。
2. 确保手机与电脑／NAS 在同一 Wi-Fi 下，进入 **「我的 → 连接我的电脑」**，填入 `http://你的电脑或NAS局域网IP:8788`（**不要填 `127.0.0.1`**）并使用第 2 步的账号登录。
3. 试着记录一段测试路线、拍照打卡、备份到电脑，并在网页后台查看、发布到发现或生成 H5 分享链接。

> 更详细的 NAS 与外网部署教程请参阅：
> - [本地部署与开源说明.md](本地部署与开源说明.md)
> - [飞牛OS部署与调试.md](飞牛OS部署与调试.md)
> - [手动开启Cloudflare隧道.md](手动开启Cloudflare隧道.md)
> - [服务端接口与运维说明 (desktop_server/README.md)](desktop_server/README.md)

---

## 数据与隐私边界

使用与部署前，请务必了解以下明确边界：

1. **三层内容彼此独立**：
   - **原始备份**：默认「仅自己可见」。每次手机重新备份或电脑端附加视频后，为避免未审查内容意外泄露，原始记录可见范围会重置为「仅自己」。
   - **发现副本**：仅包含发布时勾选的打卡与视频；修改或删除原始备份、更改原始备份可见性，**不会**自动撤回已发布的发现副本。
   - **H5 分享链接**：每次生成独立快照，默认隐藏起终点各约 100 米、去除 EXIF 并可随时关闭或到期失效；但已被他人另存的图片／文件无法通过关闭链接收回。
2. **退出账号 vs 切换地址**：
   - 在手机端「确认退出账号」会**清理本机所有记录、照片副本、下载与收藏缓存**（服务器备份和手机原相机相册不受影响），退出前请确保已完成备份。
   - 仅切换内外网或临时隧道地址变化时，请使用 **「服务器入口」下拉框** 或 **「添加／修改服务地址」**，**不要用退出账号代替换地址**；凭据过期时使用「重新验证当前账号」可保留本机未同步数据。
3. **无端到端加密**：NAS／服务器管理员可直接访问数据目录磁盘文件（`jiyi.sqlite3`、`media/`、`private-config.json`），请妥善保管服务器权限，勿将数据目录暴露在公网静态目录下。
4. **备份与迁移**：升级或迁移服务器前，请使用内置一致性快照工具备份（勿直接拷贝正在写入的 WAL 文件）：
   ```sh
   python -m desktop_server.backup --source /你的数据目录 --output /另一块磁盘的备份目录
   ```

---

## 构建、签名与开发测试

### 开发环境要求
- **客户端**：Flutter `3.41.9` / Dart `3.11.5`（依赖锁定在 [pubspec.lock](pubspec.lock)），Android SDK 最低支持 **Android 7.0 (API 24)**，支持 `arm64-v8a` / `armeabi-v7a`。
- **服务端**：Python `3.11+`（推荐 `3.13`，依赖锁定在 [desktop_server/requirements-lock.txt](desktop_server/requirements-lock.txt)），视频转码可选安装 `FFmpeg`。

### 构建 Android APK

```sh
flutter pub get
flutter build apk --release --target-platform android-arm,android-arm64
```

- **Windows 中文路径提示**：如果源码目录路径包含中文导致 Android AOT 编译失败，可使用内置脚本自动复制到纯英文临时目录编译：
  ```powershell
  powershell -ExecutionPolicy Bypass -File tools/Build-Demo.ps1
  ```
- **正式发布签名（对外分发必看）**：
  - 默认未提供签名配置时，[android/app/build.gradle.kts](android/app/build.gradle.kts) 会回退到 `debug` 签名以方便本地开发者直接构建测试。
  - 对外长期分发前，请先生成并妥善保管自己的发布密钥库，**切勿提交 `.jks` / `.keystore` 或 `key.properties`**：
    ```sh
    keytool -genkey -v -keystore android/jiyi-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias jiyi
    cp android/key.properties.example android/key.properties
    # 编辑 android/key.properties 填入你的密钥库密码、别名与路径后再执行 flutter build apk --release
    ```
  - 更换签名后通常无法覆盖安装旧 APK，且高德 Android Key 与包名 + 签名 SHA1 强绑定，请先备份数据并同步更新高德控制台。

### 运行检查与测试

```sh
# 1. Flutter 静态检查与客户端单元测试（131 项）
flutter analyze
flutter test

# 2. 服务端单元测试（57 项）
python -m pip install -r desktop_server/requirements-lock.txt
python -m unittest discover -s desktop_server -p "test_*.py" -v
```

> 仓库已配置 GitHub Actions CI（[.github/workflows/ci.yml](.github/workflows/ci.yml)），在每次 Push / PR 时自动运行 Flutter 静态检查与测试、Python 服务端测试、Docker 镜像构建验证以及敏感密钥防泄露扫描。

---

## 目录结构

```text
.
├── lib/                    # Flutter 客户端源码（页面、状态管理、同步、导出与组件）
├── android/                # Android 原生代码（高德地图 PlatformView、前台定位服务、桌面小组件）
├── desktop_server/         # 自托管电脑／NAS 服务端（FastAPI、SQLite、网页后台与 H5 查看器）
├── test/                   # Flutter 客户端与界面单元测试
├── tools/                  # 辅助脚本（Windows 英文路径构建、演示数据生成、白名单源码导出）
├── assets/                 # 开源示例轨迹（OSM）与自绘示意插图、图标及归属说明
├── docs/images/            # 脱敏界面预览图
├── .github/                # CI 工作流、Issue 与 PR 模板
├── Dockerfile              # 服务端容器镜像构建文件
├── compose.yaml            # Docker Compose 编排模板
└── .env.example            # 环境变量配置模板（不含真实密钥）
```

> 提示：项目早期原型曾使用过独立的 `share_server/`（8787 端口无鉴权分享脚本），现已被功能完整的 `desktop_server/`（8788 端口）取代；公开源码包默认不再包含旧版无鉴权分享服务。

---

## 当前限制与后续规划（Roadmap）

- **单进程熟人架构**：当前面向家庭或熟人小圈子（SQLite WAL + 单进程 Uvicorn），不承诺大规模并发或公网高可用。
- **尚未覆盖的能力**：
  - [ ] iOS 客户端支持
  - [ ] 手机端直接拍摄／选择并上传视频（当前视频仅支持在电脑网页后台附加）
  - [ ] 完全离线矢量／瓦片道路底图（当前离线模式仅显示轨迹简图）
  - [ ] 手机 App 内直接触发「删除服务器备份」与「修改密码」（当前服务端接口和电脑网页后台已支持）
  - [ ] 更多真机机型下的后台锁屏保活、通知栏与微信内置浏览器外网实测适配
- **安全提示**：路线跟走仅作参考轨迹辅助，不替代专业户外离线导航与实地安全判断。

---

## 许可、素材归属与社区参与

- **开源协议**：项目自有源码采用 [MIT License](LICENSE)。
- **第三方与素材声明**：高德 SDK、Flutter／Python 依赖、FFmpeg、OSM 示例路网及项目自绘插图的许可与归属详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 与 [assets/ATTRIBUTION.md](assets/ATTRIBUTION.md)。
- **变更记录**：查看 [CHANGELOG.md](CHANGELOG.md)。
- **参与贡献**：提交 Issue 或 PR 前请阅读 [CONTRIBUTING.md](CONTRIBUTING.md)。
- **安全反馈**：发现安全漏洞请勿在公开 Issue 披露细节，请按 [SECURITY.md](SECURITY.md) 指引通过私密渠道报告。
