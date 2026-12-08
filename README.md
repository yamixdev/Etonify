<div align="center">

<img src="android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" width="76" height="76" alt="Etonify">

# Etonify

Open-source VPN client for Android, built on a fork of sing-box.

<p dir="ltr">
  <a href="https://developer.android.com"><img src="https://img.shields.io/badge/Android-8.0%2B-14684D?style=flat&amp;logo=android&amp;logoColor=white" alt="Android 8.0+"></a>
  <a href="https://flutter.dev"><img src="https://img.shields.io/badge/Flutter-3.50.0-145D86?style=flat&amp;logo=flutter&amp;logoColor=white" alt="Flutter 3.50.0"></a>
</p>

**[Download APK](https://github.com/yamixdev/Etonify/releases/latest)** · [Changelog](CHANGELOG.md) · [Telegram](https://t.me/etonify)

<p dir="ltr">
<b>English</b> · <a href="README_ru.md">Русский</a> · <a href="README_uk.md">Українська</a> · <a href="README_cn.md">简体中文</a> · <a href="README_fa.md">فارسی</a>
</p>

</div>

<a id="quick-start"></a>

## Get connected

1. Download an APK from [GitHub Releases](https://github.com/yamixdev/Etonify/releases). Pick the **universal** APK if you're unsure which one you need.
2. Open Etonify, tap **+**, and add a subscription or server from a link, QR code, file, or your clipboard.
3. Pick a server or a group in **Proxies**, tap **Connect**, and grant Android's VPN permission.

You'll need your own server or a subscription from a provider.

<a id="features"></a>

## What you can do

- **Xray profiles on a sing-box core.** Compatible profiles keep their nested groups, routing rules, and fallback servers. For example, Etonify can use different balancers for TCP and UDP and honor the provider's weights for leastLoad.
- **A server for each network.** Assign one server to Wi-Fi and another to mobile data. If your car's Wi-Fi has no internet access, Wi-Fi exceptions can keep the VPN on mobile data when it's available.
- **Russian services direct.** With this preset, services such as VK and Ozon use the direct connection while other traffic goes through the VPN. The preset matches domains and IP ranges, and you can override its choices with your own rules.
- **One profile, multiple sources.** Add several subscription links to one profile. If a source fails to refresh, the app keeps its last downloaded servers and records the error in the update history.
- **Test servers before connecting.** Check one server or an entire group while the VPN is off. Results appear as each check finishes.
- **See which rule wins.** Enter a domain or IP in **Check route** to see which rule matches and where the traffic would go. For domains, the preview also shows which DNS handles A and AAAA queries.

For the full feature overview and setup guides, open **Settings → About → Help**. For technical details, see [Core settings](docs/core-settings.md).

<a id="compatibility"></a>

## Compatibility

- **Android 8.0 and up.** APKs are available for ARM64 and 32-bit ARM, plus the universal APK.
- **App languages.** English and Russian.
- **Imports.** Server links, sing-box JSON, Xray JSON, Clash YAML, and SIP008. Support for Xray and Clash depends on the fields the profile uses.
- **Protocols.** VLESS, VMess, Trojan, Shadowsocks, Hysteria and Hysteria2, TUIC, AnyTLS, NaiveProxy, HTTP, and SOCKS.

<a id="support"></a>
<a id="privacy"></a>

## Need help?

Tell us the app version, your Android version, and how to reproduce the issue. If it's a connection problem, you can export a log from **Settings → Logs**. The report can contain device and network details. Review it and remove subscription links and credentials before sharing.

You can manage whether the app sends your device ID (HWID) to subscription providers in **Settings → General**.

[Report an issue](https://github.com/yamixdev/Etonify/issues/new/choose) · [Telegram support](https://t.me/etonify?direct) · [Report a security issue privately](SECURITY.md)

<a id="versions"></a>
<a id="development"></a>
<a id="license"></a>

## Source and credits

MeowTeam maintains Etonify under the GPL-3.0-or-later license. [Contributing](CONTRIBUTING.md) · [Client version](pubspec.yaml) · [Bundled core](android/app/libs/libbox.provenance.json) · [License](LICENSE) · [Credits](NOTICE.md) · [Third-party notices](THIRD_PARTY_NOTICES.md)
