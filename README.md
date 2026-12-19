# Clash iOS 客户端（自签版）

基于开源 [Swihomo](https://github.com/ruattd/swihomo)（AGPL-3.0，mihomo 内核）的定制构建：
Bundle ID `com.yaku.clash`，显示名 Clash，iOS 权限只保留 packet-tunnel。

## 编译

推送到 `main` 或手动运行 Actions 里的 **Build unsigned IPA**，
云端 Mac 会拉取固定版本的 Swihomo 源码、应用 `customize.sh` 定制、
编译 mihomo 内核和 App，产出未签名 IPA 并发布到 Release `unsigned-latest`。

## 签名安装

1. 从 Release 下载 `Clash-unsigned.ipa`。
2. 用支持 VPN / Network Extension 的证书自签（主 App 和 PacketTunnel 扩展都要签，
   扩展 Bundle ID 必须是主 App 的 Bundle ID 加 `.PacketTunnel` 后缀）。
3. 安装后导入订阅，开启连接，首次会弹 VPN 配置授权，允许即可。

注意：普通证书或免费 Apple ID 没有 `packet-tunnel-provider` 权限，
签出来能装但隧道起不来。
