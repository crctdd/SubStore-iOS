# Sub-Store Docker 部署教程

> 适用于 Ubuntu / Debian 系 VPS。  
> IP 统一使用 `xx.xx.xx.xx` 表示。

---

## 1. 更新系统

```bash
# 更新软件源
sudo apt update
```

---

## 2. 安装 Docker

```bash
# 安装 Docker
sudo apt install -y docker.io
```

```bash
# 启动 Docker，并设置开机自启
sudo systemctl enable --now docker
```

```bash
# 查看 Docker 版本
docker --version
```

```bash
# 查看 Docker Compose 是否可用
docker compose version
```

只要能正常显示版本号，就可以继续。

---

## 3. 创建 Sub-Store 目录

```bash
# 创建 Sub-Store 数据目录
mkdir -p ~/sub-store/data
```

```bash
# 进入 Sub-Store 目录
cd ~/sub-store
```

---

## 4. 创建 `compose.yml`

```bash
# 创建 Docker Compose 配置
cat > compose.yml <<'EOF2'
services:
  sub-store:
    image: ghcr.io/xream/sub-store:http-meta
    container_name: sub-store
    restart: unless-stopped

    ports:
      - "3001:3001"

    volumes:
      - ./data:/opt/app/data

    environment:
      SUB_STORE_BACKEND_API_HOST: 0.0.0.0
      SUB_STORE_BACKEND_API_PORT: 3001
      SUB_STORE_BACKEND_MERGE: "true"
      SUB_STORE_FRONTEND_BACKEND_PATH: /
      SUB_STORE_CORS_ALLOWED_ORIGINS: "https://sub-store.vercel.app,http://substore.stash,https://substore.stash"
      PORT: 9876
      HOST: 127.0.0.1
EOF2
```

建议直接使用：

```text
ghcr.io/xream/sub-store:http-meta
```

部分国内服务器访问 Docker Hub 可能超时，使用 GHCR 通常更稳定。

---

## 5. 拉取 Sub-Store 镜像

```bash
# 拉取 Sub-Store 镜像
docker pull ghcr.io/xream/sub-store:http-meta
```

---

## 6. 启动 Sub-Store

```bash
# 启动 Sub-Store
docker compose up -d
```

---

## 7. 查看容器状态

```bash
# 查看运行中的 Docker 容器
docker ps
```

正常应该能看到类似：

```text
sub-store
ghcr.io/xream/sub-store:http-meta
0.0.0.0:3001->3001/tcp
```

---

## 8. 本机测试 Sub-Store

```bash
# 测试 Sub-Store 后端
curl -i http://127.0.0.1:3001/api/utils/env
```

正常应该返回：

```text
HTTP/1.1 200 OK
```

并返回 JSON 数据。

---

## 9. 放行 3001 端口

先查看 UFW 防火墙状态：

```bash
# 查看 UFW 防火墙状态
sudo ufw status
```

如果 UFW 已开启：

```bash
# 放行 Sub-Store 的 3001 TCP 端口
sudo ufw allow 3001/tcp
```

```bash
# 重新加载防火墙
sudo ufw reload
```

```bash
# 再次查看规则
sudo ufw status
```

正常应该能看到：

```text
3001/tcp    ALLOW    Anywhere
```

---

## 10. 云服务器安全组放行

如果使用腾讯云、阿里云等 VPS，还需要在云服务器后台添加入站规则：

```text
协议：TCP
端口：3001
来源：0.0.0.0/0
操作：允许
```

注意：

> UFW 和云服务器安全组，两边都要放行。

---

## 11. 公网测试

假设 VPS 公网 IP 是：

```text
xx.xx.xx.xx
```

浏览器打开：

```text
http://xx.xx.xx.xx:3001/api/utils/env
```

或者终端测试：

```bash
# 从公网地址测试 API
curl -i http://xx.xx.xx.xx:3001/api/utils/env
```

如果返回：

```text
HTTP/1.1 200 OK
```

说明部署成功。

---

## 12. Sub App 中填写

后端 URL：

```text
http://xx.xx.xx.xx:3001
```

如果 App 是分开填写：

```text
IP：xx.xx.xx.xx
端口：3001
```

---

# 常用管理命令

```bash
# 进入 Sub-Store 目录
cd ~/sub-store
```

```bash
# 查看运行状态
docker ps
```

```bash
# 查看 Sub-Store 最近 100 行日志
docker logs --tail 100 sub-store
```

```bash
# 实时查看日志
docker logs -f sub-store
```

```bash
# 重启 Sub-Store
docker restart sub-store
```

```bash
# 停止 Sub-Store
docker compose down
```

```bash
# 再次启动
docker compose up -d
```

```bash
# 更新镜像
docker compose pull
```

```bash
# 使用新镜像重新创建容器
docker compose up -d
```

---

# 数据持久化

Sub-Store 数据保存在：

```text
~/sub-store/data
```

也就是类似：

```text
/root/sub-store/data
```

或者：

```text
/home/用户名/sub-store/data
```

正常情况下，即使删除或更新 Docker 容器，订阅和配置数据仍然保存在这个目录中。

---

# 最终结构

```text
公网
 ↓
http://xx.xx.xx.xx:3001
 ↓
Docker
 ↓
Sub-Store
 ↓
~/sub-store/data
```

---

# 重要注意事项

`compose.yml` 中这一项：

```yaml
SUB_STORE_FRONTEND_BACKEND_PATH: /
```

不要改成：

```yaml
SUB_STORE_FRONTEND_BACKEND_PATH: /api
```

否则可能出现：

```text
/api/api/...
```

这种重复 API 路径问题。

---

# 安全提醒

直接开放：

```text
http://xx.xx.xx.xx:3001
```

代表 Sub-Store 后端直接暴露在公网，而且是明文 HTTP。

如果准备长期使用，建议后续改成：

```text
HTTPS 域名
↓
反向代理 / Cloudflare Tunnel
↓
127.0.0.1:3001
↓
Sub-Store
```

这样可以关闭公网 `3001`，只保留 HTTPS 入口。
