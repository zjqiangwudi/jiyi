## 改动说明

<!-- 简述本次修改解决的问题、新增能力或用户可见变化 -->

## 验证方式

- [ ] 客户端静态检查与测试通过（`flutter analyze`、`flutter test`）
- [ ] 服务端单元测试通过（`python -m unittest discover -s desktop_server -p "test_*.py"`）
- [ ] 如涉及界面／真机能力（GPS、地图手势、通知、小组件），已在真实设备或模拟器核对

## 开源与安全自查

- [ ] 未包含任何真实 API Key（高德、DeepSeek 等）、`.env`、签名证书（`.jks` / `key.properties`）或私人数据库／照片
- [ ] 原始轨迹保持 WGS84，显示坐标转换未回写原始记录
- [ ] 如修改了配置项或部署方式，已同步更新 `README.md` 或对应文档
