<div align="center">

<img src="android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" width="76" height="76" alt="Etonify">

# Etonify

适用于 Android 的开源 VPN 客户端，基于 sing-box 的分支开发。

<p dir="ltr">
  <a href="https://developer.android.com"><img src="https://img.shields.io/badge/Android-8.0%2B-14684D?style=flat&amp;logo=android&amp;logoColor=white" alt="Android 8.0+"></a>
  <a href="https://flutter.dev"><img src="https://img.shields.io/badge/Flutter-3.50.0-145D86?style=flat&amp;logo=flutter&amp;logoColor=white" alt="Flutter 3.50.0"></a>
</p>

**[下载 APK](https://github.com/yamixdev/Etonify/releases/latest)** · [更新记录](CHANGELOG.md) · [Telegram](https://t.me/etonify)

<p dir="ltr">
<a href="README.md">English</a> · <a href="README_ru.md">Русский</a> · <a href="README_uk.md">Українська</a> · <b>简体中文</b> · <a href="README_fa.md">فارسی</a>
</p>

</div>

<a id="quick-start"></a>

## 开始使用

1. 到 [GitHub Releases](https://github.com/yamixdev/Etonify/releases) 下载 APK。不确定该选哪个？下载带 **universal** 的通用包。
2. 打开 Etonify，点 **+**，用链接、二维码、文件或剪贴板导入订阅或服务器。
3. 在代理列表中选一个节点或分组，开启连接，并在 Android 弹窗中允许 VPN 权限。

连接前请准备自己的服务器，或从服务商获取订阅。

<a id="features"></a>

## Etonify 能做什么

- **在 sing-box 内核上使用 Xray 订阅。** 兼容的配置能保留嵌套分组、路由规则和备用节点。例如，可以为 TCP 和 UDP 使用不同的负载均衡组，leastLoad 也能使用服务商设置的权重。
- **为不同网络指定节点。** 可以给 Wi-Fi 和移动数据各选一个节点。车载 Wi-Fi 无法上网时，只要移动数据可用，就能通过 Wi-Fi 例外规则让 VPN 继续走移动网络。
- **俄罗斯服务直连。** 使用这个预设时，列表中的 VK、Ozon 等服务会直连，其他流量走 VPN。预设按域名和 IP 网段匹配，也可以用自定义规则指定路由。
- **一个配置可添加多个订阅源。** 可以把多个订阅链接放进同一个配置。如果某个订阅源更新失败，客户端会保留它上次下载的节点，并在更新记录中显示错误。
- **连接前先测延迟。** VPN 关闭时也可以测试单个节点或整个分组。每个节点测完就会显示结果。
- **看清哪条规则生效。** 在 **Check route** 中输入域名或 IP，就能看到匹配的规则和预计使用的线路。检查域名时，还能看到 A 和 AAAA 查询各自使用的 DNS。

想了解完整的功能和设置方法，在应用里打开 **Settings → About → Help**。技术细节见[内核设置](docs/core-settings.md)。

<a id="compatibility"></a>

## 兼容性

- **Android 8.0 或更高版本。** 提供 ARM64、32 位 ARM 和通用 APK。
- **界面语言。** 英语和俄语。
- **导入格式。** 支持服务器链接、sing-box JSON、Xray JSON、Clash YAML 和 SIP008。Xray 与 Clash 配置的兼容性取决于配置中使用的字段。
- **协议。** VLESS、VMess、Trojan、Shadowsocks、Hysteria、Hysteria2、TUIC、AnyTLS、NaiveProxy、HTTP 和 SOCKS。

<a id="support"></a>
<a id="privacy"></a>

## 遇到问题？

请告诉我们 Etonify 版本、Android 版本，以及问题是怎么出现的。遇到连接问题时，可以在设置里导出日志。报告可能包含设备和网络信息，发出前记得检查，并删掉订阅链接和账号凭据。

可以在常规设置里管理是否向订阅服务商发送设备标识（HWID）。

[报告问题](https://github.com/yamixdev/Etonify/issues/new/choose) · [Telegram 支持](https://t.me/etonify?direct) · [私下报告安全漏洞](SECURITY.md)

<a id="versions"></a>
<a id="development"></a>
<a id="license"></a>

## 源码与许可证

Etonify 由 MeowTeam 维护，采用 GPL-3.0-or-later 许可证。[参与开发](CONTRIBUTING.md) · [客户端版本](pubspec.yaml) · [内核版本](android/app/libs/libbox.provenance.json) · [许可证](LICENSE) · [致谢](NOTICE.md) · [第三方组件](THIRD_PARTY_NOTICES.md)
