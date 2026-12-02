# 手动开启 Cloudflare 临时隧道

这份说明适用于迹忆部署在飞牛 OS 的 Docker 中、并且只想在需要时临时让手机或熟人从外网访问的情况。临时隧道会把迹忆的登录、上传、记录和分享请求转发给 Cloudflare；只给可信的人使用。不要把飞牛管理页面、SSH 或 Docker 套接字暴露到公网。

## 在飞牛 Docker 页面启动

1. 登录飞牛，在「Docker → 容器」确认迹忆服务容器正在运行，端口为 `8788`。
2. 打开「Docker → 镜像」，搜索并下载 `cloudflare/cloudflared:latest`。
3. 创建一个新容器，名称填写 `jiyi-test-tunnel`。启动命令填写：

   ```text
   tunnel --no-autoupdate --protocol http2 --url http://jiyi:8788
   ```

4. 网络选择与迹忆服务相同的 Docker 网络（当前 Compose 项目通常是 `jiyi_default`）。不要映射端口，也不要使用 host 网络。
5. 重启策略选择「不自动重启」或「无」。创建并启动容器。
6. 打开容器的「日志」，找到形如 `https://xxxxx.trycloudflare.com` 的地址。该地址就是手机使用的临时 HTTPS 入口。
7. 在同一手机浏览器打开 `https://你的临时地址/api/v2/status`。看到迹忆返回的状态 JSON 后，再将入口填入 App 的「服务器入口」。不要在网址末尾添加接口路径。

如果页面日志暂时没有地址，等待约半分钟后刷新日志。若出现无法解析 `jiyi`，说明容器没有加入迹忆所在的 Docker 网络；编辑容器网络后重启。

## 用飞牛 SSH 手动启停（可选）

SSH 登录飞牛后，可按顺序执行以下命令。以下命令只创建临时转发容器，不更改迹忆记录或照片：

```sh
docker run -d --name jiyi-test-tunnel \
  --network jiyi_default --restart=no \
  cloudflare/cloudflared:latest \
  tunnel --no-autoupdate --protocol http2 --url http://jiyi:8788
docker logs jiyi-test-tunnel 2>&1 | grep -oE 'https://[-a-z0-9]+\.trycloudflare\.com' | tail -n 1
```

复制输出的 HTTPS 地址。在飞牛 Docker 容器详情里也可以查看日志。

关闭隧道：

```sh
docker stop jiyi-test-tunnel
```

再次开启：

```sh
docker start jiyi-test-tunnel
docker logs jiyi-test-tunnel 2>&1 | grep -oE 'https://[-a-z0-9]+\.trycloudflare\.com' | tail -n 1
```

若容器已被删除，需要重新执行上面的 `docker run` 命令。只删除名称为 `jiyi-test-tunnel` 的隧道容器，不要删除迹忆服务容器或数据目录。

## 地址变化与停止使用

Quick Tunnel 是临时入口，容器被删除重建后可能获得不同域名；NAS 重启后也需要手动启动。每次重新生成地址，都要在 App「服务器入口」更新地址。切换入口不需要退出账号，退出会清理手机上的本地记录。

若要用新的地址生成 H5 分享链接，管理员还需在迹忆后台「服务配置」更新公开地址；已经发出的旧分享链接仍取决于原分享地址是否可访问。

停止时在飞牛 Docker 页面停止 `jiyi-test-tunnel` 容器，或执行 `docker stop jiyi-test-tunnel`。停止隧道不会删除 NAS 上的照片和记录。
