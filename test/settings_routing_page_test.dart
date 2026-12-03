import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meow_client/app/app_settings_controller.dart';
import 'package:meow_client/app/providers/app_dependency_providers.dart';
import 'package:meow_client/app/providers/app_settings_commands_provider.dart';
import 'package:meow_client/app/providers/app_settings_provider.dart';
import 'package:meow_client/data/adblock/ad_block_rule_set_service.dart';
import 'package:meow_client/data/local/app_settings_store.dart';
import 'package:meow_client/data/routing/russia_route_data_service.dart';
import 'package:meow_client/data/routing/traffic_route_inspector.dart';
import 'package:meow_client/data/routing/traffic_rule_override.dart';
import 'package:meow_client/data/routing/traffic_rule_preset.dart';
import 'package:meow_client/features/settings/settings_routing_page.dart';
import 'package:meow_client/features/settings/traffic_rule_tools.dart';
import 'package:meow_client/features/settings/traffic_rules_page.dart';
import 'package:meow_client/l10n/app_localizations.dart';
import 'package:meow_client/widgets/app_loading_indicator.dart';

void main() {
  testWidgets('custom rules validate input and save the normalized rule', (
    tester,
  ) async {
    List<TrafficRuleOverride>? saved;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                saved = await Navigator.of(context)
                    .push<List<TrafficRuleOverride>>(
                      MaterialPageRoute(
                        builder: (_) =>
                            const TrafficRuleOverridesPage(rules: []),
                      ),
                    );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final l10n = AppLocalizations.of(
      tester.element(find.byType(TrafficRuleOverridesPage)),
    );
    await tester.tap(find.text(l10n.add));
    await tester.pumpAndSettle();
    final value = find.byKey(const ValueKey('traffic-rule-override-value'));
    final saveRule = find.byKey(const ValueKey('traffic-rules-save-rule'));
    await tester.enterText(value, 'https://example.org/path');
    await tester.ensureVisible(saveRule);
    await tester.tap(saveRule);
    await tester.pumpAndSettle();
    expect(find.text(l10n.trafficRuleInvalid), findsOneWidget);
    await tester.enterText(value, '*.Example.ORG');
    await tester.ensureVisible(saveRule);
    await tester.tap(saveRule);
    await tester.pumpAndSettle();
    expect(find.text('example.org'), findsOneWidget);
    expect(saved, isNull);
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
    await tester.tap(find.byKey(const ValueKey('traffic-rules-save-list')));
    await tester.pumpAndSettle();
    expect(saved!.single.value, 'example.org');
    expect(saved!.single.action, TrafficRuleAction.vpn);
    expect(saved!.single.enabled, isFalse);
  });

  testWidgets('rule sheet accepts an IP and edits it with the keyboard open', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(340, 680)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    List<TrafficRuleOverride>? saved;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                saved = await Navigator.of(context)
                    .push<List<TrafficRuleOverride>>(
                      MaterialPageRoute(
                        builder: (_) => const TrafficRuleOverridesPage(
                          rules: [],
                          splitRoutingMode: SplitRoutingMode.bypassSelected,
                        ),
                      ),
                    );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final l10n = AppLocalizations.of(
      tester.element(find.byType(TrafficRuleOverridesPage)),
    );
    expect(
      find.text(l10n.splitRoutingModeBypassSelectedSubtitle),
      findsOneWidget,
    );
    final add = find.widgetWithText(FilledButton, l10n.add);
    await tester.ensureVisible(add);
    await tester.tap(add);
    await tester.pumpAndSettle();

    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pumpAndSettle();
    final value = find.byKey(const ValueKey('traffic-rule-override-value'));
    await tester.enterText(value, '192.0.2.31/24');
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ChoiceChip>(
            find.widgetWithText(ChoiceChip, l10n.trafficRuleIpCidr),
          )
          .selected,
      isTrue,
    );
    final direct = find.widgetWithText(ChoiceChip, l10n.trafficRuleDirect);
    await tester.ensureVisible(direct);
    await tester.tap(direct);
    await tester.pumpAndSettle();
    final saveRule = find.byKey(const ValueKey('traffic-rules-save-rule'));
    await tester.ensureVisible(saveRule);
    await tester.tap(saveRule);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();

    expect(find.text('192.0.2.0/24'), findsOneWidget);
    final edit = find.text('192.0.2.0/24');
    await tester.ensureVisible(edit);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    await tester.enterText(value, '203.0.113.10');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('203.0.113.10/32'), findsOneWidget);
    expect(saved, isNull);
    await tester.tap(find.byKey(const ValueKey('traffic-rules-save-list')));
    await tester.pumpAndSettle();
    expect(saved!.single.value, '203.0.113.10/32');
    expect(saved!.single.action, TrafficRuleAction.direct);
    expect(tester.takeException(), isNull);
  });

  testWidgets('route check uses the expressive loader without resizing', (
    tester,
  ) async {
    final pending = Completer<TrafficRoutePreview>();
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: TrafficRoutePreviewPage(
          splitRoutingMode: SplitRoutingMode.proxySelected,
          onInspect: (_) {
            calls++;
            return pending.future;
          },
        ),
      ),
    );
    final l10n = AppLocalizations.of(
      tester.element(find.byType(TrafficRoutePreviewPage)),
    );
    expect(
      find.text(l10n.splitRoutingModeProxySelectedSubtitle),
      findsOneWidget,
    );
    expect(find.text(l10n.splitRoutingRulesHint), findsOneWidget);
    final target = find.byKey(const ValueKey('traffic-route-preview-target'));
    await tester.enterText(target, 'example.org');
    final check = find.widgetWithText(
      FilledButton,
      l10n.trafficRoutePreviewTitle,
    );
    final idleSize = tester.getSize(check);
    await tester.tap(check);
    await tester.pump();

    expect(find.byType(AppLoadingIndicator), findsOneWidget);
    expect(tester.getSize(check), idleSize);
    await tester.tap(check);
    await tester.pump();
    expect(calls, 1);

    pending.complete(
      const TrafficRoutePreview(
        target: 'example.org',
        route: TrafficRuleMatch(tag: 'direct', ruleIndex: null, label: ''),
        dns: null,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AppLoadingIndicator), findsNothing);
    expect(find.textContaining(l10n.trafficRuleDirect), findsOneWidget);
  });

  testWidgets('route preview shows the resolver and clears stale results', (
    tester,
  ) async {
    final checked = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: TrafficRoutePreviewPage(
          onInspect: (target) async {
            checked.add(target);
            return TrafficRoutePreview(
              target: target,
              route: const TrafficRuleMatch(
                tag: 'direct',
                ruleIndex: null,
                label: 'route.final',
              ),
              dns: const TrafficRuleMatch(
                tag: 'dns-remote',
                ruleIndex: 2,
                label: 'domain',
                resolver: 'dns.example.org',
                detour: 'select',
              ),
            );
          },
        ),
      ),
    );
    final target = find.byKey(const ValueKey('traffic-route-preview-target'));
    await tester.enterText(target, 'example.org');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(checked, ['example.org']);
    expect(find.textContaining('dns.example.org'), findsOneWidget);
    await tester.enterText(target, 'example.net');
    await tester.pumpAndSettle();
    expect(find.textContaining('dns.example.org'), findsNothing);
  });

  testWidgets(
    'traffic preparation shows progress and keeps selection disabled',
    (tester) async {
      final preparation = Completer<RussiaRouteDataStatus>();
      final selected = <TrafficRulePreset>[];
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ru'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: TrafficRulesPage(
            currentPreset: TrafficRulePreset.none,
            currentStatus: const RussiaRouteDataStatus.unavailable(),
            onPrepareRuleData: (_) => preparation.future,
            onPresetChanged: selected.add,
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Подготавливаем правило…'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNull);
      await tester.tap(find.text('.RU без VPN'));
      await tester.pump();
      expect(selected, isEmpty);
      preparation.complete(
        const RussiaRouteDataStatus(
          available: true,
          sourceName: 'bundled',
          versionTag: 'test',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNotNull);
    },
  );

  testWidgets('a selected RU preset shows incomplete data and can retry', (
    tester,
  ) async {
    var prepares = 0;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: TrafficRulesPage(
          currentPreset: TrafficRulePreset.russianServicesDirect,
          currentStatus: const RussiaRouteDataStatus.unavailable(),
          onPrepareRuleData: (_) async => ++prepares == 1
              ? const RussiaRouteDataStatus.unavailable()
              : const RussiaRouteDataStatus(
                  available: true,
                  sourceName: 'bundled',
                  versionTag: 'test',
                ),
          onPresetChanged: (_) => fail('Repair must preserve the selection'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final unavailable = find.text('Данные правила ещё не подготовлены');
    expect(unavailable, findsOneWidget);
    await tester.tap(unavailable);
    await tester.pumpAndSettle();
    expect(prepares, 2);
    expect(unavailable, findsNothing);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
  });

  const readyFilter = AdBlockRuleSetStatus(
    available: true,
    providerName: 'AdGuard DNS Filter',
    sourceUrl: AdBlockRuleSetService.sourceUrl,
    blockRuleSetPath: '/filter.srs',
    blockedDomainCount: 120,
  );

  testWidgets('first filter action prepares before enabling blocking', (
    tester,
  ) async {
    final download = Completer<AdBlockRuleSetStatus>();
    final enabledValues = <bool>[];
    await _pumpPage(
      tester,
      const RussiaRouteDataStatus.unavailable(),
      scrollTo: 'Фильтр ещё не скачан',
      downloadAdBlock: () => download.future,
      onAdBlockEnabled: enabledValues.add,
    );
    expect(find.text('Включить локальную блокировку'), findsNothing);
    expect(
      find.text(
        'Скачиваем список с AdGuard и сохраняем его локально для sing-box.',
      ),
      findsNothing,
    );
    await tester.scrollUntilVisible(find.text('Скачать и включить'), 150);
    await tester.tap(find.text('Скачать и включить'));
    await tester.pump();
    expect(find.byType(AppLinearProgressIndicator), findsOneWidget);
    expect(
      tester
          .widget<AppLinearProgressIndicator>(
            find.byType(AppLinearProgressIndicator),
          )
          .value,
      isNull,
    );
    expect(enabledValues, isEmpty);
    download.complete(readyFilter);
    await tester.pumpAndSettle();
    expect(enabledValues, [true]);
    expect(find.byType(AppLinearProgressIndicator), findsNothing);
    expect(find.text('Включить локальную блокировку'), findsOneWidget);
    expect(find.text('Обновить'), findsOneWidget);
    expect(find.text('Удалить'), findsOneWidget);
  });

  testWidgets('failed first filter download stays off and can retry', (
    tester,
  ) async {
    final enabledValues = <bool>[];
    await _pumpPage(
      tester,
      const RussiaRouteDataStatus.unavailable(),
      scrollTo: 'Фильтр ещё не скачан',
      downloadAdBlock: () async => throw StateError('offline'),
      onAdBlockEnabled: enabledValues.add,
    );
    await tester.scrollUntilVisible(find.text('Скачать и включить'), 150);
    await tester.tap(find.text('Скачать и включить'));
    await tester.pumpAndSettle();
    expect(enabledValues, isEmpty);
    expect(find.text('Фильтр ещё не скачан'), findsOneWidget);
    expect(find.text('Скачать и включить'), findsOneWidget);
    expect(find.text('Включить локальную блокировку'), findsNothing);
  });

  testWidgets('deleting a prepared filter does not report a download', (
    tester,
  ) async {
    final deletion = Completer<AdBlockRuleSetStatus>();
    final enabledValues = <bool>[];
    await _pumpPage(
      tester,
      const RussiaRouteDataStatus.unavailable(),
      scrollTo: 'Удалить',
      adBlockStatus: readyFilter,
      adBlockEnabled: true,
      deleteAdBlock: () => deletion.future,
      onAdBlockEnabled: enabledValues.add,
    );
    await tester.tap(find.text('Удалить'));
    await tester.pump();
    expect(find.text('Скачиваем и собираем локальный фильтр...'), findsNothing);
    expect(find.text('Удаляем фильтр…'), findsOneWidget);
    expect(enabledValues, isEmpty);
    deletion.complete(const AdBlockRuleSetStatus.unavailable());
    await tester.pumpAndSettle();
    expect(enabledValues, [false]);
    expect(find.text('Скачать и включить'), findsOneWidget);
    expect(find.text('Включить локальную блокировку'), findsNothing);
  });

  testWidgets('failed filter update retains ready filter and enabled state', (
    tester,
  ) async {
    final enabledValues = <bool>[];
    final controller = await _pumpPage(
      tester,
      const RussiaRouteDataStatus.unavailable(),
      scrollTo: 'Обновить',
      adBlockStatus: readyFilter,
      adBlockEnabled: true,
      downloadAdBlock: () async => throw StateError('offline'),
      onAdBlockEnabled: enabledValues.add,
    );
    await tester.tap(find.text('Обновить'));
    await tester.pumpAndSettle();
    expect(controller.adBlockEnabled, isTrue);
    expect(enabledValues, isEmpty);
    expect(find.text('Фильтр готов, доменов: 120'), findsOneWidget);
    expect(find.text('Удалить'), findsOneWidget);
  });

  testWidgets(
    'selected traffic rule has one card and aligned selection control',
    (tester) async {
      await _pumpPage(
        tester,
        const RussiaRouteDataStatus.unavailable(),
        currentPreset: TrafficRulePreset.aiViaVpn,
      );
      await tester.tap(find.text('Правила трафика'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.info_outline_rounded), findsNWidgets(3));
      final selected = find.byIcon(Icons.check_circle_rounded);
      final infos = find.byIcon(Icons.info_outline_rounded);
      expect(
        tester.getCenter(selected).dy,
        closeTo(tester.getCenter(infos.at(1)).dy, 1),
      );
      final subtitle = tester.widget<Text>(
        find.text('Нейросети через VPN, остальной трафик напрямую.'),
      );
      expect(subtitle.maxLines, isNull);
      expect(subtitle.overflow, isNot(TextOverflow.ellipsis));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'large text keeps traffic rule descriptions and controls reachable',
    (tester) async {
      await _pumpPage(
        tester,
        const RussiaRouteDataStatus.unavailable(),
        currentPreset: TrafficRulePreset.aiViaVpn,
        textScale: 1.6,
      );
      await tester.tap(find.text('Правила трафика'));
      await tester.pumpAndSettle();
      final selected = find.byIcon(Icons.check_circle_rounded);
      final selectedCard = find.ancestor(
        of: selected,
        matching: find.byType(Card),
      );
      final info = find.descendant(
        of: selectedCard,
        matching: find.byIcon(Icons.info_outline_rounded),
      );
      expect(
        tester.getCenter(selected).dy,
        closeTo(tester.getCenter(info).dy, 1),
      );
      await tester.scrollUntilVisible(
        find.text('Социальные сети через VPN'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.text(
          'Соцсети и мессенджеры через VPN, остальной трафик напрямую.',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'large text and keyboard keep controls reachable without overflow',
    (tester) async {
      await _pumpPage(
        tester,
        const RussiaRouteDataStatus.unavailable(),
        textScale: 1.6,
        keyboardInset: 300,
        installedApps: [
          {'packageName': 'com.example.app', 'label': 'Example'},
        ],
        scrollTo: 'Раздельная маршрутизация',
      );
      await tester.tap(find.text('Раздельная маршрутизация'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(
        find.text('Example'),
        200,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('split-routing-app-list')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Example'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('split-routing-apply')), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
  testWidgets('app lists remain independent drafts until Apply', (
    tester,
  ) async {
    var applies = 0;
    final controller = await _pumpPage(
      tester,
      const RussiaRouteDataStatus.unavailable(),
      installedApps: [
        {'packageName': 'org.telegram.messenger', 'label': 'Telegram'},
        {'packageName': 'com.example.mail', 'label': 'Mail'},
      ],
      scrollTo: 'Раздельная маршрутизация',
      onSplitRoutingPackagesChanged: (_) => applies++,
    );
    await tester.tap(find.text('Раздельная маршрутизация'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch));
    await tester.tap(
      find.byKey(const ValueKey('split-app-org.telegram.messenger')),
    );
    await tester.tap(find.text('Вне VPN'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('split-app-com.example.mail')));
    await tester.tap(find.text('Через VPN'));
    await tester.pumpAndSettle();
    expect(applies, 0);
    expect(controller.splitRoutingMode, SplitRoutingMode.disabled);
    final telegram = find.descendant(
      of: find.byKey(const ValueKey('split-app-org.telegram.messenger')),
      matching: find.byType(Checkbox),
    );
    expect(tester.widget<Checkbox>(telegram).value, isTrue);
    await tester.tap(find.byKey(const ValueKey('split-routing-apply')));
    await tester.pumpAndSettle();
    expect(applies, 1);
    expect(controller.splitRoutingIncludedPackages, ['org.telegram.messenger']);
    expect(controller.splitRoutingExcludedPackages, ['com.example.mail']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
    'empty cache still loads apps when old selected package is missing',
    (tester) async {
      await _pumpPage(
        tester,
        const RussiaRouteDataStatus.unavailable(),
        splitRoutingMode: SplitRoutingMode.proxySelected,
        splitRoutingPackages: ['com.old.removed'],
        preloadApps: [
          {'packageName': 'com.google.android.youtube', 'label': 'YouTube'},
        ],
        scrollTo: 'Раздельная маршрутизация',
      );
      await tester.tap(find.text('Раздельная маршрутизация'));
      await tester.pumpAndSettle();
      expect(find.text('YouTube'), findsOneWidget);
      expect(find.text('com.old.removed'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets('large app catalog builds only viewport and searches packages', (
    tester,
  ) async {
    await _pumpPage(
      tester,
      const RussiaRouteDataStatus.unavailable(),
      installedApps: List.generate(
        1000,
        (i) => {'packageName': 'com.example.app$i', 'label': 'App $i'},
      ),
      scrollTo: 'Раздельная маршрутизация',
    );
    await tester.tap(find.text('Раздельная маршрутизация'));
    await tester.pumpAndSettle();
    expect(find.byType(Checkbox).evaluate().length, lessThan(25));
    await tester.enterText(find.byType(TextField), 'com.example.app999');
    await tester.pump(const Duration(milliseconds: 160));
    await tester.pumpAndSettle();
    expect(find.text('App 999'), findsOneWidget);
    expect(find.byType(Checkbox), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('enabled empty app list is never applied as unrestricted VPN', (
    tester,
  ) async {
    List<String>? applied;
    await _pumpPage(
      tester,
      const RussiaRouteDataStatus.unavailable(),
      scrollTo: 'Раздельная маршрутизация',
      onSplitRoutingPackagesChanged: (v) => applied = v,
    );
    await tester.tap(find.text('Раздельная маршрутизация'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch));
    await tester.tap(find.byKey(const ValueKey('split-routing-apply')));
    await tester.pumpAndSettle();
    expect(applied, isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  testWidgets('split routing opens a dedicated page with independent modes', (
    tester,
  ) async {
    await _pumpPage(
      tester,
      const RussiaRouteDataStatus.unavailable(),
      scrollTo: 'Раздельная маршрутизация',
    );
    await tester.tap(find.text('Раздельная маршрутизация'));
    await tester.pumpAndSettle();
    expect(find.byType(SegmentedButton<SplitRoutingMode>), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.byKey(const ValueKey('split-routing-apply')), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  testWidgets('traffic rules replace the old smart routing entry', (
    tester,
  ) async {
    await _pumpPage(tester, const RussiaRouteDataStatus.unavailable());

    expect(find.text('Правила трафика'), findsOneWidget);
    expect(find.text('Умная маршрутизация'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('traffic rules show three presets without duplicate navigation', (
    tester,
  ) async {
    await _pumpPage(tester, const RussiaRouteDataStatus.unavailable());

    await tester.tap(find.text('Правила трафика'));
    await tester.pumpAndSettle();

    expect(find.text('.RU без VPN'), findsOneWidget);
    expect(find.text('Нейросети через VPN'), findsOneWidget);
    expect(find.text('Социальные сети через VPN'), findsOneWidget);
    expect(find.text('Правила от разработчика'), findsNothing);
    expect(
      find.text(
        'Одновременно можно включить только одно правило трафика — так правила не конфликтуют между собой.',
      ),
      findsNothing,
    );
    expect(find.text('🇷🇺'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('traffic rule card opens details and developer profile', (
    tester,
  ) async {
    await _pumpPage(tester, const RussiaRouteDataStatus.unavailable());

    await tester.tap(find.text('Правила трафика'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.info_outline_rounded).first);
    await tester.pumpAndSettle();

    expect(find.text('ОПИСАНИЕ'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Применить правило'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('yamixdev'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('yamixdev'));
    await tester.pumpAndSettle();

    expect(find.text('Bio'), findsOneWidget);
    expect(find.text('Telegram'), findsOneWidget);
    expect(find.text('GitHub'), findsOneWidget);

    await tester.tap(find.byTooltip('Проверено'));
    await tester.pumpAndSettle();
    expect(find.text('Участник проекта Etonify.'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('selected split app keeps name and package on separate rows', (
    tester,
  ) async {
    await _pumpPage(
      tester,
      const RussiaRouteDataStatus.unavailable(),
      splitRoutingMode: SplitRoutingMode.bypassSelected,
      splitRoutingPackages: const ['org.telegram.messenger'],
      installedApps: const [
        {
          'packageName': 'org.telegram.messenger',
          'label': 'Telegram',
          'system': false,
          'launchable': true,
        },
      ],
      scrollTo: 'Telegram',
    );

    expect(find.text('Telegram'), findsOneWidget);
    expect(find.text('org.telegram.messenger'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('missing selected app does not repeat package as its name', (
    tester,
  ) async {
    await _pumpPage(
      tester,
      const RussiaRouteDataStatus.unavailable(),
      splitRoutingMode: SplitRoutingMode.bypassSelected,
      splitRoutingPackages: const ['com.example.removed'],
      scrollTo: 'Приложение не найдено',
    );

    expect(find.text('Приложение не найдено'), findsOneWidget);
    expect(find.text('com.example.removed'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('selected split app can be removed without reopening picker', (
    tester,
  ) async {
    List<String>? changedPackages;
    await _pumpPage(
      tester,
      const RussiaRouteDataStatus.unavailable(),
      splitRoutingMode: SplitRoutingMode.bypassSelected,
      splitRoutingPackages: const ['org.telegram.messenger'],
      installedApps: const [
        {
          'packageName': 'org.telegram.messenger',
          'label': 'Telegram',
          'system': false,
          'launchable': true,
        },
      ],
      scrollTo: 'Telegram',
      onSplitRoutingPackagesChanged: (value) => changedPackages = value,
    );

    await tester.tap(
      find.byKey(const ValueKey('split-app-org.telegram.messenger')),
    );
    await tester.pumpAndSettle();
    // Selecting a row is a draft; disable the now-empty mode before applying.
    expect(changedPackages, isNull);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('split-routing-apply')));
    await tester.pumpAndSettle();
    expect(changedPackages, isEmpty);
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}

Future<AppSettingsController> _pumpPage(
  WidgetTester tester,
  RussiaRouteDataStatus routeStatus, {
  SplitRoutingMode splitRoutingMode = SplitRoutingMode.disabled,
  List<String> splitRoutingPackages = const [],
  List<Map<String, dynamic>> installedApps = const [],
  List<Map<String, dynamic>>? preloadApps,
  double textScale = 1,
  double keyboardInset = 0,
  String scrollTo = 'Правила трафика',
  ValueChanged<List<String>>? onSplitRoutingPackagesChanged,
  AdBlockRuleSetStatus adBlockStatus = const AdBlockRuleSetStatus.unavailable(),
  bool adBlockEnabled = false,
  Future<AdBlockRuleSetStatus> Function()? downloadAdBlock,
  Future<AdBlockRuleSetStatus> Function()? deleteAdBlock,
  ValueChanged<bool>? onAdBlockEnabled,
  TrafficRulePreset currentPreset = TrafficRulePreset.none,
}) async {
  await tester.binding.setSurfaceSize(const Size(420, 860));
  addTearDown(() => tester.binding.setSurfaceSize(null));

  final controller = AppSettingsController()
    ..blockLeaks = true
    ..adBlockEnabled = adBlockEnabled
    ..trafficRulePreset = currentPreset
    ..bypassLocalNetwork = true
    ..vpnInboundEnabled = true
    ..splitRoutingMode = splitRoutingMode
    ..splitRoutingPackages = splitRoutingPackages;

  final commands = AppSettingsCommands();
  commands.bindRoutingHandlers(
    setBlockLeaks: (_) {},
    setAdBlockEnabled: onAdBlockEnabled ?? (_) {},
    downloadAdBlockRuleSet:
        downloadAdBlock ?? () async => const AdBlockRuleSetStatus.unavailable(),
    deleteAdBlockRuleSet:
        deleteAdBlock ?? () async => const AdBlockRuleSetStatus.unavailable(),
    refreshRoutingRuleData: () async => routeStatus,
    setTrafficRulePreset: (_) {},
    prepareTrafficRuleData: (_) async => routeStatus,
    setBypassLocalNetwork: (_) {},
    setSplitRoutingMode: (_) {},
    setSplitRoutingPackages: onSplitRoutingPackagesChanged ?? (_) {},
    preloadInstalledApps: () async => preloadApps ?? installedApps,
    applySplitRoutingSettings: (mode, included, excluded) async {
      controller.setSplitRoutingSettings(
        mode: mode,
        included: included,
        excluded: excluded,
      );
      onSplitRoutingPackagesChanged?.call(controller.splitRoutingPackages);
      return true;
    },
  );

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appSettingsControllerProvider.overrideWithValue(controller),
        appSettingsCommandsProvider.overrideWithValue(commands),
        adBlockStatusProvider.overrideWith(
          () => AdBlockStatusNotifier(adBlockStatus),
        ),
        russiaRouteDataStatusProvider.overrideWith(
          () => RussiaRouteDataStatusNotifier(routeStatus),
        ),
        installedAppsCacheProvider.overrideWith(
          () => InstalledAppsCacheNotifier(installedApps),
        ),
      ],
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            viewInsets: EdgeInsets.only(bottom: keyboardInset),
          ),
          child: child!,
        ),
        locale: Locale('ru'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: appLocalizationsDelegates,
        home: SettingsRoutingPage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final inSplitPage =
      scrollTo == 'Telegram' || scrollTo == 'Приложение не найдено';
  await tester.scrollUntilVisible(
    find.text(inSplitPage ? 'Раздельная маршрутизация' : scrollTo),
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  if (inSplitPage) {
    await tester.tap(find.text('Раздельная маршрутизация'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text(scrollTo),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
  }
  return controller;
}
