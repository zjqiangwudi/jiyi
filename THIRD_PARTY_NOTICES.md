# 第三方内容与服务

项目自行编写的代码采用根目录 MIT License。以下服务、依赖和素材保留各自许可，不因本项目开源而变更：

- 高德 Android SDK 与 JS API：高德专有服务，需由每位自行部署者申请自己的 Android / Web JS API Key，并按高德条款确认服务范围、额度和授权。代码开源、不上架或熟人使用，不自动改变地图服务许可。高德安全密钥仅由部署者保存在服务端，仓库中不包含可用凭据。[高德文档](https://developer.amap.com/api/android-sdk/summary/)
- Flutter、Dart、flutter_map、latlong2、image_picker、path_provider：按各自上游许可证使用，版本见 `pubspec.lock`。flutter_map 在本版仅用于离线轨迹简图，不请求 OpenTopoMap / OSM 底图。
- FastAPI、Starlette、Uvicorn、HTTPX、Pydantic、Pillow 等：按各上游许可证使用，固定版本见 `desktop_server/requirements-lock.txt`。
- Android 原生单元测试使用 JUnit 4（仅测试依赖，不打入 App 运行包），依其 [Eclipse Public License 1.0](https://github.com/junit-team/junit4/blob/main/LICENSE-junit.txt) 使用。
- FFmpeg：由部署者的系统或容器安装，实际许可证取决于其构建选项。原始视频属于上传者，不因使用本项目而授权他人使用。
- 示例轨迹来自 OpenStreetMap 路网，来源、原始 ID 与许可说明见 `assets/demo_route.json` 和 `assets/ATTRIBUTION.md`。改用高德底图不改变这份示例数据的来源。
- 当前公开源码中的示例封面为项目自行生成的示意插图，生成工具与来源见 `assets/ATTRIBUTION.md`。早期原型的 Start Bootstrap 照片不包含在公开导出中。私人上传照片、文字、视频不纳入项目软件许可证。

高德标识、版权信息与审图信息由 SDK 提供，地图界面保留显示。不同区域的覆盖和服务权限需由部署者验证。
