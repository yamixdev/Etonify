import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meow_client/app/providers/app_settings_commands_provider.dart';
import 'package:meow_client/app/providers/app_settings_provider.dart';
import 'package:meow_client/core/widgets/input_formatters.dart';
import 'package:meow_client/data/local/app_settings_store.dart';
import 'package:meow_client/features/settings/settings_ui.dart';
import 'package:meow_client/l10n/generated/app_localizations.dart';
import 'package:meow_client/widgets/progressive_blur_scaffold.dart';

String dnsResolverFieldText(String value) {
  final trimmed = value.trim();
  if (!trimmed.toLowerCase().startsWith('udp://')) {
    return trimmed;
  }
  final endpoint = trimmed.substring('udp://'.length);
  if (endpoint.startsWith('[') && endpoint.endsWith(']')) {
    return endpoint.substring(1, endpoint.length - 1);
  }
  return endpoint;
}

String dnsResolverProtocolLabel(String value) {
  final normalized = normalizeDnsResolverInput(value).toLowerCase();
  if (normalized.startsWith('tcp://')) return 'TCP';
  if (normalized.startsWith('tls://')) return 'TLS';
  if (normalized.startsWith('https://')) return 'HTTPS';
  if (normalized.startsWith('device://')) return 'Android';
  return 'UDP';
}

class SettingsDnsPage extends ConsumerWidget {
  const SettingsDnsPage({super.key});

  static const _presets = <_DnsPreset>[
    _DnsPreset('device', '', 'device://network'),
    _DnsPreset('cloudflare', 'Cloudflare 1.1.1.1', 'udp://1.1.1.1'),
    _DnsPreset(
      'cloudflare_dot',
      'Cloudflare DoT',
      defaultSecureDnsDirectResolver,
    ),
    _DnsPreset(
      'cloudflare_doh',
      'Cloudflare DoH',
      defaultSecureDnsProxyResolver,
    ),
  ];

  Future<void> _editResolver(
    BuildContext context,
    WidgetRef ref, {
    required bool direct,
  }) async {
    final settings = ref.read(appSettingsProvider).controller;
    final l10n = AppLocalizations.of(context);
    final secureOnly = settings.dnsSecureOnly;
    final allowSystem =
        direct &&
        (!settings.dnsDirectThroughProxy ||
            settings.dnsDirectResolver == sharedProxyDnsResolver);
    final presets = [
      if (direct) ...[
        _DnsPreset(
          sharedProxyDnsPreset,
          l10n.dnsSharedProxyPreset,
          sharedProxyDnsResolver,
        ),
        _DnsPreset(
          defaultDnsDirectPreset,
          l10n.dnsYandexPreset,
          defaultDnsDirectResolver,
        ),
        _DnsPreset('yandex_doh', l10n.dnsYandexDohPreset, yandexDohResolver),
      ],
      ..._presets,
    ];
    final current = direct
        ? settings.dnsDirectResolver
        : settings.dnsProxyResolver;
    final result = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => _DnsResolverSheet(
        title: direct ? l10n.dnsDirectTitle : l10n.dnsProxyTitle,
        helpText: direct
            ? l10n.dnsDirectResolverHelp
            : l10n.dnsProxyResolverHelp,
        resolver: current,
        resolverHint: direct
            ? (secureOnly
                  ? yandexDohResolver
                  : dnsResolverFieldText(defaultDnsDirectResolver))
            : (secureOnly ? defaultSecureDnsProxyResolver : '1.1.1.1'),
        secureOnly: secureOnly,
        allowSystem: allowSystem,
        presets: presets.where(
          (preset) =>
              (allowSystem || preset.id != 'device') &&
              (!secureOnly ||
                  preset.id == sharedProxyDnsPreset ||
                  isEncryptedDnsResolver(preset.value)),
        ),
      ),
    );
    if (result == null || !context.mounted) return;
    final latest = ref.read(appSettingsProvider).controller;
    if ((latest.dnsSecureOnly &&
            !(direct && result == sharedProxyDnsResolver) &&
            !isEncryptedDnsResolver(result)) ||
        (result == 'device://network' &&
            (!direct ||
                (latest.dnsDirectThroughProxy &&
                    latest.dnsDirectResolver != sharedProxyDnsResolver)))) {
      return;
    }
    final preset = presets.where((item) => item.value == result).firstOrNull;
    final commands = ref.read(appSettingsCommandsProvider);
    // Selecting a preset already applies its matching resolver. The address
    // setter repairs previously saved preset/address mismatches as well.
    if (direct) {
      if (result == 'device://network' && latest.dnsDirectThroughProxy) {
        commands.setDnsDirectThroughProxy(false);
      }
      commands.setDnsDirectPreset(preset?.id ?? 'custom');
      commands.setDnsDirectResolver(result);
    } else {
      commands.setDnsProxyPreset(preset?.id ?? 'custom');
      commands.setDnsProxyResolver(result);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;
    final settings = ref.watch(appSettingsProvider).controller;
    final commands = ref.read(appSettingsCommandsProvider);
    final directIsSystem =
        normalizeDnsResolverInput(settings.dnsDirectResolver) ==
        'device://network';
    final directUsesProxyDns =
        settings.dnsDirectResolver == sharedProxyDnsResolver;
    final fakeIpAvailable =
        settings.vpnInboundEnabled &&
        settings.splitRoutingMode == SplitRoutingMode.disabled;

    return ProgressiveBlurScaffold(
      appBar: AppBar(title: Text(l10n.dnsTitle)),
      body: Theme(
        data: settingsTileTheme(context),
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            settingsScreenPadding.left,
            progressiveHeaderTopPadding(context, settingsScreenPadding.top),
            settingsScreenPadding.right,
            appBottomSafePadding(context, settingsScreenPadding.bottom),
          ),
          children: [
            SettingsTileGroup(
              dividerIndent: 72,
              children: [
                _resolverTile(
                  context,
                  ref,
                  direct: true,
                  resolver: settings.dnsDirectResolver,
                ),
                _resolverTile(
                  context,
                  ref,
                  direct: false,
                  resolver: settings.dnsProxyResolver,
                ),
              ],
            ),
            const Gap(settingsSectionGap),
            SettingsTileGroup(
              dividerIndent: 72,
              children: [
                SwitchListTile(
                  secondary: SettingsLeadingIcon(
                    icon: Icons.enhanced_encryption_rounded,
                    color: cs.primary,
                  ),
                  title: Text(l10n.dnsSecureOnlyTitle),
                  subtitle: Text(l10n.dnsSecureOnlySubtitle),
                  value: settings.dnsSecureOnly,
                  onChanged: commands.setDnsSecureOnly,
                ),
                SwitchListTile(
                  secondary: SettingsLeadingIcon(
                    icon: Icons.route_rounded,
                    color: cs.primary,
                  ),
                  title: Text(l10n.dnsDirectThroughProxyTitle),
                  subtitle: Text(
                    directUsesProxyDns
                        ? l10n.dnsSharedProxyDescription
                        : directIsSystem
                        ? l10n.dnsSystemProxyUnavailable
                        : l10n.dnsDirectThroughProxySubtitle,
                  ),
                  value: directUsesProxyDns || settings.dnsDirectThroughProxy,
                  onChanged:
                      directUsesProxyDns ||
                          (directIsSystem && !settings.dnsDirectThroughProxy)
                      ? null
                      : commands.setDnsDirectThroughProxy,
                ),
              ],
            ),
            const Gap(settingsSectionGap),
            SettingsTileGroup(
              children: [
                SwitchListTile(
                  key: const ValueKey('dns-fake-ip'),
                  secondary: SettingsLeadingIcon(
                    icon: Icons.dns_rounded,
                    color: cs.primary,
                  ),
                  title: Text(l10n.experimentalFakeIpTitle),
                  subtitle: Text(
                    fakeIpAvailable
                        ? l10n.experimentalFakeIpSubtitle
                        : l10n.experimentalFakeIpUnavailableSubtitle,
                  ),
                  value: settings.experimentalFakeIpEnabled,
                  onChanged: fakeIpAvailable
                      ? commands.setExperimentalFakeIpEnabled
                      : null,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _resolverTile(
    BuildContext context,
    WidgetRef ref, {
    required bool direct,
    required String resolver,
  }) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;
    final system = normalizeDnsResolverInput(resolver) == 'device://network';
    final address = direct && resolver == sharedProxyDnsResolver
        ? l10n.dnsSharedProxyPreset
        : system
        ? direct
              ? l10n.dnsPresetDevice
              : l10n.dnsSystemProxyUnavailable
        : '${dnsResolverProtocolLabel(resolver)} · ${dnsResolverFieldText(resolver)}';
    return ListTile(
      key: ValueKey(direct ? 'dns-edit-direct' : 'dns-edit-proxy'),
      leading: SettingsLeadingIcon(
        icon: direct ? Icons.bolt_rounded : Icons.shield_rounded,
        color: cs.primary,
      ),
      title: Text(direct ? l10n.dnsDirectTitle : l10n.dnsProxyTitle),
      subtitle: Text(address, maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () => _editResolver(context, ref, direct: direct),
    );
  }
}

class _DnsPreset {
  const _DnsPreset(this.id, this.label, this.value);
  final String id;
  final String label;
  final String value;
}

class _DnsResolverSheet extends StatefulWidget {
  const _DnsResolverSheet({
    required this.title,
    required this.helpText,
    required this.resolver,
    required this.resolverHint,
    required this.secureOnly,
    required this.allowSystem,
    required this.presets,
  });

  final String title;
  final String helpText;
  final String resolver;
  final String resolverHint;
  final bool secureOnly;
  final bool allowSystem;
  final Iterable<_DnsPreset> presets;

  @override
  State<_DnsResolverSheet> createState() => _DnsResolverSheetState();
}

class _DnsResolverSheetState extends State<_DnsResolverSheet> {
  late bool _useSharedProxyDns = widget.resolver == sharedProxyDnsResolver;
  late final _controller = TextEditingController(
    text: _useSharedProxyDns ? '' : dnsResolverFieldText(widget.resolver),
  );
  String? _error;
  bool _showHelp = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    if (_useSharedProxyDns) {
      Navigator.pop(context, sharedProxyDnsResolver);
      return;
    }
    final l10n = AppLocalizations.of(context);
    final value = normalizeDnsResolverInput(_controller.text);
    final uri = Uri.tryParse(value);
    String? error;
    if (value == 'device://network') {
      if (!widget.allowSystem) error = l10n.dnsSystemProxyUnavailable;
    } else if (uri == null ||
        !{'udp', 'tcp', 'tls', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        RegExp(r'\s').hasMatch(_controller.text.trim()) ||
        (uri.hasPort && (uri.port < 1 || uri.port > 65535)) ||
        (uri.scheme != 'https' && uri.path.isNotEmpty) ||
        (uri.hasQuery &&
            (uri.scheme != 'tls' ||
                uri.queryParameters.keys.any((key) => key != 'server_name')))) {
      error = l10n.dnsResolverInvalid;
    }
    if (error == null && widget.secureOnly && !isEncryptedDnsResolver(value)) {
      error = l10n.dnsResolverEncryptedRequired;
    }
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final selected = _useSharedProxyDns
        ? sharedProxyDnsResolver
        : normalizeDnsResolverInput(_controller.text);
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      widget.title,
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    isSelected: _showHelp,
                    tooltip: l10n.dnsResolverHelpTooltip,
                    icon: const Icon(Icons.help_outline_rounded, size: 20),
                    selectedIcon: const Icon(Icons.help_rounded, size: 20),
                    onPressed: () => setState(() => _showHelp = !_showHelp),
                  ),
                ],
              ),
              if (_showHelp)
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      widget.helpText,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                ),
              const Gap(16),
              TextField(
                key: const ValueKey('dns-resolver-input'),
                controller: _controller,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.done,
                autocorrect: false,
                enableSuggestions: false,
                inputFormatters: [noNewlineInputFormatter],
                onChanged: (_) => setState(() {
                  _useSharedProxyDns = false;
                  _error = null;
                }),
                onSubmitted: (_) => FocusScope.of(context).unfocus(),
                decoration: InputDecoration(
                  labelText: l10n.dnsResolverTitle,
                  hintText: _useSharedProxyDns
                      ? l10n.dnsSharedProxyPreset
                      : widget.resolverHint,
                  errorText: _error,
                  errorMaxLines: 3,
                ),
              ),
              const Gap(16),
              Text(l10n.dnsQuickResolvers, style: theme.textTheme.titleSmall),
              const Gap(4),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final preset in widget.presets)
                    ChoiceChip(
                      label: Text(
                        preset.id == 'device'
                            ? l10n.dnsPresetDevice
                            : preset.label,
                      ),
                      selected: selected == preset.value,
                      onSelected: (_) => setState(() {
                        _useSharedProxyDns = preset.id == sharedProxyDnsPreset;
                        _controller.text = _useSharedProxyDns
                            ? ''
                            : dnsResolverFieldText(preset.value);
                        _error = null;
                      }),
                    ),
                ],
              ),
              const Gap(16),
              FilledButton(onPressed: _save, child: Text(l10n.saveAction)),
            ],
          ),
        ),
      ),
    );
  }
}
