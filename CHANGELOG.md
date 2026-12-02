# 更新日志 (Changelog)

本文件记录迹忆（Jiyi）开源发布相关的关键变更。

## 1.0.0

- 正式发布开源版本 **1.0.0**（客户端 `1.0.0+21`、服务端 `1.0.0`），Android 应用显示名称统一为「迹忆」。
- 新增 GitHub Actions 自动发版工作流（`.github/workflows/release.yml`），推送 `v*` 标签自动运行完整检查并构建发布无内置 Key 的 Android APK、服务端精简包与 `SHA256SUMS.txt` 至 GitHub Releases。
- 仓库结构彻底清理，仅保留纯净开源代码与脱敏示例资源。

## 0.16.2（开源发布整理）

### 新增与增强
- **账号与数据生命周期**：
  - 服务端新增 `DELETE /api/v2/records/{record_id}`，支持删除个人备份记录并自动回收未被其他记录、发现副本或有效分享链接引用的孤儿媒体文件；电脑网页后台已接入「删除备份」操作。
  - 新增用户自助改密接口 `POST /api/v2/me/password`（管理员与普通成员均可使用，修改后自动注销其他设备会话并刷新当前令牌）及 `POST /api/v2/logout-others`；电脑网页后台已接入「修改密码」入口。
  - 新增后台「服务配置 → 外网入口」在线配置 `publicUrl`（`PUT /api/v2/admin/config/public`），保存后免重启立即生效；Quick Tunnel 下的邀请链接自动使用当前隧道地址。
  - 启动与清理时自动回收过期分享链接与超期历史会话／邀请码。
- **安全与性能改进**：
  - 优化登录／注册／初始化限流策略：仅在验证失败时计入限流次数，避免正常多次登录触发误封；新增 `JIYI_TRUST_PROXY=1` 选项，在可信私网反向代理或 Cloudflare Quick Tunnel 后按真实客户端 IP 独立限流。
  - 优化 HTTP 缓存头策略：静态资源（`/static/*`）启用浏览器缓存，媒体资源启用 `private, no-cache` 配合 ETag 协商校验，API 与隐私页面保持 `no-store`。
  - 加强轨迹点入库字段类型与经纬度范围校验（`desktop_server/record_data.py`）。
- **开源工程化**：
  - 彻底移除工作区所有本地高德 API Key 文件，并加强 `tools/export_source.py` 凭据扫描规则。
  - 新增 Android 正式发布签名模板 [android/key.properties.example](android/key.properties.example)，并在 `android/app/build.gradle.kts` 中支持存在 `key.properties` 时自动启用正式签名、缺失时回退调试签名。
  - 修复客户端单元测试依赖私有本地目录（`设计预览/`、`.qa/`）的问题，确保在干净克隆与 CI 环境下全部通过。
  - 新增 GitHub Actions CI 工作流（`.github/workflows/ci.yml`）、PR 模板及脱敏界面预览图，统一客户端／服务端版本号与开源文档为 `0.16.2`。

## 0.16.0

- Android 照片地图支持收起为序号圆点、长按上下滑动切图与触觉反馈。
- 支持客户端多服务地址记忆与内外网无缝切换，凭据过期支持保留本机数据重新验证。
- 支持后台网页端「服务配置」在线填写并脱敏保存高德 Web Key 与 DeepSeek Key，客户端内置「我的 → 地图配置」独立填写 Android 高德 Key。
- 完整的账号备份恢复、账号级收藏同步、圈子发现版本记录与评论回复、参考路线跟走与 Android 桌面小组件。
