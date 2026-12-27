import 'dart:async';
import 'dart:convert';
import 'dart:collection';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:meow_client/app/active_proxy_ip_controller.dart';
import 'package:meow_client/app/app_background_tasks.dart';
import 'package:meow_client/app/app_bootstrap_controller.dart';
import 'package:meow_client/app/app_launch_connection_policy.dart';
import 'package:meow_client/app/app_root_shell.dart';
import 'package:meow_client/app/app_settings_controller.dart';
import 'package:meow_client/app/async_write_queue.dart';
import 'package:meow_client/app/automatic_url_test_policy.dart';
import 'package:meow_client/app/coordinators/app_traffic_monitor.dart';
import 'package:meow_client/app/coordinators/deep_link_import_coordinator.dart';
import 'package:meow_client/app/coordinators/proxy_location_coordinator.dart';
import 'package:meow_client/app/group_url_test_scheduler.dart';
import 'package:meow_client/app/latency_coordinator.dart';
import 'package:meow_client/app/latency_dependencies.dart';
import 'package:meow_client/app/network_recovery_controller.dart';
import 'package:meow_client/app/offline_url_test_requests.dart';
import 'package:meow_client/app/offline_url_test_session.dart';
import 'package:meow_client/app/physical_network_transition.dart';
import 'package:meow_client/app/providers/app_dependency_providers.dart';
import 'package:meow_client/app/providers/app_settings_commands_provider.dart';
import 'package:meow_client/app/providers/app_settings_provider.dart';
import 'package:meow_client/app/providers/proxy_runtime_providers.dart';
import 'package:meow_client/app/providers/subscription_catalog_provider.dart';
import 'package:meow_client/app/providers/vpn_lifecycle_commands_provider.dart';
import 'package:meow_client/app/providers/vpn_runtime_state_provider.dart';
import 'package:meow_client/app/proxy_exclusion_sync.dart';
import 'package:meow_client/app/proxy_runtime_controller.dart';
import 'package:meow_client/app/proxy_selection_controller.dart';
import 'package:meow_client/app/runtime_command_coordinator.dart';
import 'package:meow_client/app/runtime_connection_controller.dart';
import 'package:meow_client/app/runtime_event_controller.dart';
import 'package:meow_client/app/runtime_intent_controller.dart';
import 'package:meow_client/app/runtime_lifecycle_controller.dart';
import 'package:meow_client/app/runtime_operation_coordinator.dart';
import 'package:meow_client/app/runtime_recovery_controller.dart';
import 'package:meow_client/app/runtime_recovery_policy.dart';
import 'package:meow_client/app/runtime_session_coordinator.dart';
import 'package:meow_client/app/singbox_config_coordinator.dart';
import 'package:meow_client/app/split_routing_reset_session.dart';
import 'package:meow_client/app/startup_latency_deadline_controller.dart';
import 'package:meow_client/app/startup_url_test_handoff.dart';
import 'package:meow_client/app/subscription_coordinator.dart';
import 'package:meow_client/app/subscription_profile_flow_controller.dart';
import 'package:meow_client/app/subscription_profile_import_controller.dart';
import 'package:meow_client/app/subscription_runtime_controller.dart';
import 'package:meow_client/app/vpn_notification_latency.dart';
import 'package:meow_client/core/lowest_proxy_groups.dart';
import 'package:meow_client/core/outbound_location.dart';
import 'package:meow_client/core/proxy_group_country.dart';
import 'package:meow_client/core/proxy_protocol_labels.dart';
import 'package:meow_client/core/proxy_selection_catalog.dart';
import 'package:meow_client/core/widgets/app_notice.dart';
import 'package:meow_client/data/adblock/ad_block_rule_set_service.dart';
import 'package:meow_client/data/local/app_settings_store.dart';
import 'package:meow_client/data/routing/russia_route_data_service.dart';
import 'package:meow_client/data/routing/traffic_route_inspector.dart';
import 'package:meow_client/data/routing/traffic_rule_override.dart';
import 'package:meow_client/data/routing/traffic_rule_preset.dart';
import 'package:meow_client/data/subscription/subscription_background_updates.dart';
import 'package:meow_client/data/subscription/subscription_fetcher.dart';
import 'package:meow_client/data/subscription/subscription_refresh_report.dart';
import 'package:meow_client/data/subscription/subscription_store.dart';
import 'package:meow_client/data/update/app_update_channel.dart';
import 'package:meow_client/data/update/app_update_service.dart';
import 'package:meow_client/features/home/home_presentation_builder.dart';
import 'package:meow_client/features/home/public_ip_controller.dart';
import 'package:meow_client/features/home/server_ip_metadata.dart';
import 'package:meow_client/features/home/tabbed_home_shell.dart';
import 'package:meow_client/features/home/traffic_dashboard_page.dart';
import 'package:meow_client/features/legal/legal_consent_page.dart';
import 'package:meow_client/features/proxies/proxies_presentation_builder.dart';
import 'package:meow_client/features/proxies/proxy_exclusions_page.dart';
import 'package:meow_client/features/proxies/proxy_latency_button.dart';
import 'package:meow_client/features/proxies/proxy_panel_shell.dart';
import 'package:meow_client/features/settings/changelog_page.dart';
import 'package:meow_client/features/settings/settings_about_page.dart';
import 'package:meow_client/features/settings/settings_backup_actions.dart';
import 'package:meow_client/features/settings/settings_core_page.dart';
import 'package:meow_client/features/settings/settings_dns_page.dart';
import 'package:meow_client/features/settings/settings_experimental_page.dart';
import 'package:meow_client/features/settings/settings_general_page.dart';
import 'package:meow_client/features/settings/settings_inbound_page.dart';
import 'package:meow_client/features/settings/settings_logs_page.dart';
import 'package:meow_client/features/settings/settings_network_servers_page.dart';
import 'package:meow_client/features/settings/settings_page.dart';
import 'package:meow_client/features/settings/settings_presentation_builder.dart';
import 'package:meow_client/features/settings/settings_speed_test_page.dart';
import 'package:meow_client/features/settings/settings_routing_page.dart';
import 'package:meow_client/features/settings/settings_security_page.dart';
import 'package:meow_client/features/settings/settings_subscriptions_page.dart';
import 'package:meow_client/features/settings/settings_update_page.dart';
import 'package:meow_client/features/settings/update_installation.dart';
import 'package:meow_client/features/settings/app_update_prompt.dart';
import 'package:meow_client/features/subscriptions/subscription_error_message.dart';
import 'package:meow_client/features/subscriptions/subscription_refresh_report_page.dart';
import 'package:meow_client/features/subscriptions/subscriptions_page.dart';
import 'package:meow_client/features/welcome/welcome_page.dart';
import 'package:meow_client/l10n/generated/app_localizations.dart';
import 'package:meow_client/logging/app_log_store.dart';
import 'package:meow_client/models/app_view_models.dart';
import 'package:meow_client/models/core_integration_diagnostics.dart';
import 'package:meow_client/models/proxy_exclusion_rules.dart';
import 'package:meow_client/models/proxy_outbound_lookup.dart';
import 'package:meow_client/models/proxy_runtime_visual_state.dart';
import 'package:meow_client/models/server_connection_info.dart';
import 'package:meow_client/models/subscription.dart';
import 'package:meow_client/models/subscription_ping_snapshot.dart';
import 'package:meow_client/models/url_test_progress.dart';
import 'package:meow_client/platform/network_server_settings.dart';
import 'package:meow_client/platform/quick_settings_tile_installer.dart';
import 'package:meow_client/platform/windows/windows_storage_error.dart';
import 'package:meow_client/singbox/core_config_migration.dart';
import 'package:meow_client/singbox/libbox_capabilities.dart';
import 'package:meow_client/singbox/singbox_config_builder.dart';
import 'package:meow_client/models/xray_provider_profile.dart';
import 'package:meow_client/singbox/singbox_runtime.dart';
import 'package:meow_client/theme/app_theme.dart';
import 'package:meow_client/widgets/app_loading_indicator.dart';
import 'package:meow_client/widgets/country_flag_badge.dart';
import 'package:meow_client/widgets/floating_navigation_insets.dart';

typedef _PendingLatestPing = ({
  String profileId,
  Object profileToken,
  String tag,
  String outboundKey,
  int ping,
  int retries,
});

class MeowClient extends ConsumerStatefulWidget {
  const MeowClient({super.key, this.store});

  final AppSettingsStore? store;

  @override
  ConsumerState<MeowClient> createState() => _MeowClientState();
}

class _MeowClientState extends ConsumerState<MeowClient>
    with WidgetsBindingObserver {
  static const _fallbackClientVersionLabel = '0.3.10';
  static const _requiredLegalVersion = '0.2.1';
  static final RegExp _quickTileCountryCodePattern = RegExp(r'^[A-Z]{2}$');
  static const _derivedCacheBuildDebounce = Duration(milliseconds: 160);
  static const _networkHeartbeatIntervalSeconds = 240;
  static const _runtimeRecoveryStatusLogInterval = Duration(seconds: 5);
  static const _subscriptionOperationSoftWarningDelay = Duration(seconds: 15);
  static const _subscriptionOperationTimeout = Duration(seconds: 30);
  static const _androidImageCacheMaximumBytes = 32 * 1024 * 1024;
  static const _androidImageCacheMaximumEntries = 64;
  static const _proxyChainTargetSourceCacheMaximumEntries = 2;
  static const _largeProxyListCacheReleaseThreshold = 500;
  static const _veryLargeProxyListCacheReleaseThreshold = 2000;
  static const _largeProxyListCacheReleaseDelay = Duration(seconds: 25);
  static const _veryLargeProxyListCacheReleaseDelay = Duration(seconds: 12);
  static const _splitRoutingTemporarilyDisabled = false;
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  late ThemeData _lightTheme;
  late ThemeData _darkTheme;
  late ThemeData _amoledTheme;
  AppSettingsStore? _store;
  Timer? _subscriptionAutoRefreshTimer;
  final _subscriptionApplyWait = SubscriptionApplyWait();
  DateTime? _subscriptionAutoRefreshDeadline;
  Timer? _derivedCacheBuildTimer;
  Timer? _proxyListCacheReleaseTimer;
  Timer? _vpnNotificationSyncTimer;
  Timer? _resumeForegroundSyncTimer;
  Timer? _saveStateDebounceTimer;
  late final AsyncWriteQueue<AppSettingsState> _stateSaveQueue;
  bool _autoRefreshInFlight = false;
  bool _refreshOverdueOnEntryPending = false;
  bool _backgroundSubscriptionSyncInFlight = false;
  bool _backgroundSubscriptionSyncQueued = false;
  String? _subscriptionReloadDeferredUntilDisconnect;
  bool _backgroundSubscriptionReloadPending = false;
  bool _ownsStore = false;
  bool _ready = false;
  bool _storageBootstrapFailed = false;
  bool _launchAutoConnectAttempted = false;
  bool _onboardingCompleted = false;
  String _acceptedLegalVersion = '';
  int? _acceptedLegalAtMillis;
  bool _runtimeErrorDialogVisible = false;
  bool _noValidOutboundsDialogVisible = false;
  bool _hwidNoticeDialogShowing = false;
  bool _settingsBackupOperationInFlight = false;
  bool _proxyPanelInteractionActive = false;
  bool _proxyPanelOpen = false;
  bool _tabbedProxyListRetained = false;
  int _proxyPanelResetGeneration = 0;
  String _clientVersionLabel = _fallbackClientVersionLabel;
  int _clientVersionCode = 0;
  String _clientPackageName = '';
  String? _lastUpdateCleanupNoticeVersion;
  final _appUpdateOffer = ValueNotifier<AppUpdateCheckResult?>(null);
  bool _updateCleanupInFlight = false;
  bool _notificationPermissionPromptAttempted = false;
  bool _notificationPermissionRequestInFlight = false;
  String _lastVpnNotificationPresentationSignature = '';
  late final SingboxRuntime _singboxRuntime;
  late final AppUpdateService _appUpdateService;
  late final RussiaRouteDataService _russiaRouteDataService;
  late final VpnLifecycleCommands _vpnLifecycleCommands;
  late final AppSettingsCommands _appSettingsCommands;
  late final ProxyLocationCoordinator _proxyLocationCoordinator;
  late final ProxyLocationResultBatcher _visibleLocationResultBatcher;
  final Set<String> _visibleProxyLocationLookups = <String>{};
  final Map<String, List<ValueGetter<bool>>> _visibleProxyLocationInterests =
      {};
  late final AppTrafficMonitor _appTrafficMonitor;
  final _publicIpController = PublicIpController();
  final _serverIpMetadataController = ServerIpMetadataController();
  final _serverConnectionInfo = ValueNotifier(const ServerConnectionInfo());
  bool _trafficDashboardSheetOpen = false;
  late final DeepLinkImportCoordinator _deepLinkImportCoordinator;
  Future<void>? _adBlockStatusLoad;
  RussiaRouteDataStatus _russiaRouteDataStatus =
      const RussiaRouteDataStatus.unavailable();
  List<Map<String, dynamic>> _installedAppsCache =
      const <Map<String, dynamic>>[];
  Future<List<Map<String, dynamic>>>? _installedAppsWarmupFuture;
  int _installedAppsCacheGeneration = 0;
  DateTime? _connectedSince;
  int _networkInterfaceGeneration = 0;
  int _derivedCacheBuildGeneration = 0;
  final ProxyCacheBuildCoordinator _proxyCacheBuildCoordinator =
      ProxyCacheBuildCoordinator();
  final ProxyServerCatalogCache _proxyServerCatalog = ProxyServerCatalogCache();
  String? _lastEmptyAfterDropInvalidWarningSubscriptionId;
  String? _lastWireGuardWarningSubscriptionId;
  ActiveProxyIpSnapshot _activeProxyIp = const ActiveProxyIpSnapshot.idle();
  final ProxySelectionController _proxySelection = ProxySelectionController();
  int _startupUrlTestSelectionEpoch = 0;
  final ActiveProxyIpController _activeProxyIpController =
      ActiveProxyIpController();
  late final AppBootstrapController _bootstrapController;
  late final RuntimeLifecycleController _runtimeLifecycle;
  final RuntimeConnectionController _runtimeConnection =
      RuntimeConnectionController();
  final RuntimeIntentController _runtimeIntent = RuntimeIntentController();
  int _lastNativeRuntimeStateRevision = -1;
  int _manualStartStateRevision = -1;
  final RuntimeOperationCoordinator _runtimeOperations =
      RuntimeOperationCoordinator();
  final RuntimeRecoveryController _runtimeRecovery =
      RuntimeRecoveryController();
  final NetworkRecoveryController _networkRecovery =
      NetworkRecoveryController();
  final RuntimeSessionCoordinator _runtimeSession = RuntimeSessionCoordinator();
  late final RuntimeCommandCoordinator _runtimeCommands;
  late final SingboxConfigCoordinator _configCoordinator;
  late final RuntimeEventController _runtimeEvents;
  final ProxyRuntimeController _proxyRuntime = ProxyRuntimeController();
  late final LatencyCoordinator _latencyCoordinator;
  CoreConfigMigrationResult? _pendingCoreConfigMigration;
  Future<LibboxCapabilities>? _startupCoreReady;
  SplitRoutingResetSession _splitRoutingResetSession = SplitRoutingResetSession(
    pending: false,
  );
  final GroupUrlTestScheduler _groupUrlTestScheduler = GroupUrlTestScheduler();
  final DeferredAutomaticUrlTest _deferredAutomaticUrlTest =
      DeferredAutomaticUrlTest();
  final PeriodicUrlTestDeadline _periodicUrlTestDeadline =
      PeriodicUrlTestDeadline();
  final StartupLatencyDeadlineController _startupLatencyDeadline =
      StartupLatencyDeadlineController();
  final ValueNotifier<bool> _urlTestInFlightNotifier = ValueNotifier<bool>(
    false,
  );
  final ValueNotifier<UrlTestProgressState> _urlTestProgressNotifier =
      ValueNotifier<UrlTestProgressState>(const UrlTestProgressState());
  final UrlTestProgressCounter _urlTestProgressCounter =
      UrlTestProgressCounter();
  bool _partialGroupUrlTestInProgress = false;
  Set<String> _partialUrlTestTags = const {};
  final PendingRuntimeUrlTestResults _pendingUrlTestResults =
      PendingRuntimeUrlTestResults();
  OfflineUrlTestSession? _offlineUrlTestSession;
  final _offlineUrlTestRequests = OfflineUrlTestRequests();
  int? _offlineUrlTestPreparingGeneration;
  bool _offlineProgressPublished = false;
  ProbeConfigBuildResult? _offlineProbeConfig;
  bool _offlineProbeRunning = false;
  String? _offlineProbeStartError;
  bool _automaticSubscriptionApplyInFlight = false;
  bool _manualUrlTestPreparing = false;
  Future<bool>? _manualRowUrlTestPreparation;
  final Set<String> _pendingTargetVisualTags = {};
  int _offlineProbeRuntimeGeneration = 0;
  int _physicalNetworkEpoch = 0;
  String _physicalInterfaceKey = '';
  int _lastRuntimeNetworkEventGeneration = 0;
  int _networkLatencyHistoryNotBeforeSeconds = 0;
  Map<String, dynamic> _nativeNetworkServerSnapshot = const {};
  ({String profileId, int runtime, int network, String tag})?
  _lastRuntimeGroupSelection;
  int _offlineSessionSequence = 0;
  int _offlineStartGeneration = 0;
  bool _fullUrlTestSessionRunning = false;
  bool _urlTestCancelled = false;
  int _startupGroupUrlTestNativeGeneration = 0;
  late final SubscriptionCoordinator _subscriptionCoordinator;
  static const SubscriptionProfileFlowController _subscriptionProfileFlow =
      SubscriptionProfileFlowController();
  final DeferredProfileDeletionReload _deferredProfileDeletionReload =
      DeferredProfileDeletionReload();
  AppProfileSummary? _activeProfileCache;
  AppProxySummary? _displayProxyCache;
  List<AppProxySummary> _activeProxiesCache = const [];
  late final ProxyRuntimeVisualStore _proxyRuntimeVisualStates;
  Map<String, AppProxySummary> _proxySummariesByTagCache =
      const <String, AppProxySummary>{};
  Map<String, List<AppProxySummary>> _activeGroupChildrenByTagCache =
      const <String, List<AppProxySummary>>{};
  Map<String, String> _groupCountryCodesCache = const {};
  int _activeTopLevelProxiesCount = 0;
  bool _fullProxyListCacheReady = false;
  bool _fullProxyListCacheRequested = false;
  Subscription? _activeLookupSubscription;
  ProxyOutboundLookup _activeOutboundByTagLookup =
      ProxyOutboundLookup.forSubscription(null);
  Iterable<Outbound> get _activeVisibleOutboundsLookup =>
      _activeOutboundByTagLookup.visibleOutbounds;
  Map<String, SubscriptionGroup> _activeGroupByTagLookup = const {};
  Map<String, String> _tileGroupLabels = const {};
  final Map<String, String> _unselectedGroupProtocolLabels = {};
  Object? _latencyMembersGroupSource;
  Object? _latencyMembersServerSource;
  Map<String, Set<String>> _latencyMembersGraph = const {};
  final Map<String, List<String>> _latencyMembersCache = {};
  Object? _latencyDependencyGroupSource;
  int _latencyChildMembershipGeneration = 0;
  int _latencyDependencyChildGeneration = -1;
  LatencyDependencyIndex? _latencyDependencyIndex;
  final Map<
    String,
    ({
      bool showGroupMembers,
      String payloadRevision,
      List<AppProxySummary> targets,
    })
  >
  _proxyChainTargetSourceCache = {};
  String? _lastQuickSettingsTileLabel;
  ColorScheme? _dynamicLightScheme;
  ColorScheme? _dynamicDarkScheme;
  int _groupsEventsSinceLastDiagnosticsLog = 0;
  DateTime? _lastGroupsDiagnosticsLogAt;
  Set<String> _preloadedProxyFlagCodes = const <String>{};
  static const _maximumPreloadedProxyFlags = 24;
  AppLifecycleState _appLifecycleState = AppLifecycleState.resumed;
  AppSettingsState? _lastAppliedSettingsState;
  Timer? _settingsConfigApplyTimer;
  Timer? _proxyVisualRevisionDebounceTimer;
  int _settingsConfigApplyGeneration = 0;
  int _pendingSettingsConfigApplyGeneration = 0;
  bool _pendingSettingsFullRestart = false;

  VpnRuntimeState get _vpnRuntimeState => ref.read(vpnRuntimeStateProvider);
  AppConnectionPhase get _connectionPhase => _vpnRuntimeState.phase;
  bool get _connected => _vpnRuntimeState.connected;
  bool get _starting => _vpnRuntimeState.starting;
  bool get _runtimeTransitionInProgress =>
      _vpnRuntimeState.transitionInProgress;
  bool get _runtimeDesiredByUser => _runtimeIntent.desiredByUser;
  bool get _retryRuntimeOnResume => _runtimeIntent.retryOnResume;
  bool get _invalidOutboundRetryScheduled => _runtimeRecovery.retryScheduled;
  Set<String> get _excludedRuntimeOutboundTags =>
      _runtimeRecovery.excludedOutboundTags;

  static final _noProxyExclusions = ProxyExclusionRules();
  Subscription? _exclusionCacheSource;
  ProxyExclusionRules? _exclusionCacheRules;
  Set<String> _excludedTagsCache = const {};
  Subscription? _eligibleSubscriptionCache;
  Subscription? _runtimeSubscriptionCache;
  Future<void>? _legacyExclusionBinding;
  String? _savedExclusionSnapshotKey;
  String? _pendingExclusionSnapshotKey;
  Future<void>? _pendingExclusionSnapshot;
  late final _liveExclusionSync = ProxyExclusionSync(
    apply: (tags, generation) => _singboxRuntime.setUrlTestExcludedOutbounds(
      tags: tags,
      runtimeGeneration: generation,
    ),
  );

  ProxyExclusionRules _exclusionsFor(Subscription? subscription) =>
      _settings.proxyExclusionsByProfile[subscription?.id] ??
      _noProxyExclusions;

  void _ensureExclusionCache(Subscription? subscription) {
    final rules = _exclusionsFor(subscription);
    final previous = _exclusionCacheSource;
    if (identical(rules, _exclusionCacheRules)) {
      if (identical(previous, subscription)) return;
      if (previous != null &&
          subscription != null &&
          subscriptionPingSnapshotsHaveSameStructure(previous, subscription)) {
        final eligible = _eligibleSubscriptionCache!;
        final runtime = _runtimeSubscriptionCache!;
        _eligibleSubscriptionCache = refreshSubscriptionProjectionPings(
          eligible,
          previous,
          subscription,
        );
        _runtimeSubscriptionCache = identical(eligible, runtime)
            ? _eligibleSubscriptionCache
            : refreshSubscriptionProjectionPings(
                runtime,
                previous,
                subscription,
              );
        _exclusionCacheSource = subscription;
        return;
      }
    }
    _exclusionCacheSource = subscription;
    _exclusionCacheRules = rules;
    final projection = subscription == null || !rules.hasActiveExclusions
        ? null
        : rules.prepare(subscription);
    _excludedTagsCache = projection?.excludedTags ?? const {};
    _eligibleSubscriptionCache =
        projection?.eligibleSubscription ?? subscription;
    _runtimeSubscriptionCache = projection?.runtimeSubscription ?? subscription;
  }

  Set<String> get _userExcludedTags {
    _ensureExclusionCache(_activeSubscription);
    return _excludedTagsCache;
  }

  Subscription? _eligibleSubscription(Subscription? subscription) {
    _ensureExclusionCache(subscription);
    return _eligibleSubscriptionCache;
  }

  Subscription? _runtimeSubscription() {
    _ensureExclusionCache(_activeSubscription);
    return _runtimeSubscriptionCache;
  }

  void _syncLiveExclusionPolicy() {
    if (!Platform.isAndroid ||
        !_connected ||
        !_runtimeOperations.diagnosticsReady) {
      return;
    }
    final generation = _runtimeOperations.nativeRuntimeGeneration;
    if (generation <= 0) return;
    final tags = _userExcludedTags.toList()..sort();
    if (tags.isEmpty && !_liveExclusionSync.hasPolicy) return;
    unawaited(
      _liveExclusionSync
          .synchronize(tags: tags, runtimeGeneration: generation)
          .then((_) => _persistExclusionSnapshot())
          .catchError((Object error) {
            // Retry only on a later real policy/runtime event, never a polling loop.
            AppLogStore.warning(
              'proxy exclusions',
              'Policy sync rejected: $error',
            );
          }),
    );
  }

  Future<void> _persistExclusionSnapshot() {
    final subscription = _activeSubscription;
    if (subscription == null) return Future.value();
    final rules = _exclusionsFor(subscription);
    final excluded = _userExcludedTags.toList()..sort();
    final key = jsonEncode([
      subscription.id,
      subscription.payloadRevision,
      identityHashCode(rules),
      _proxySelection.generation,
      excluded,
    ]);
    if (_savedExclusionSnapshotKey == key) return Future.value();
    if (_pendingExclusionSnapshotKey == key) return _pendingExclusionSnapshot!;
    final selection = _proxySelection.generation;
    bool current() =>
        mounted &&
        _activeSubscription?.id == subscription.id &&
        _activeSubscription?.payloadRevision == subscription.payloadRevision &&
        _proxySelection.isCurrentGeneration(selection) &&
        identical(_exclusionsFor(_activeSubscription), rules) &&
        setEquals(_userExcludedTags, excluded.toSet());
    final task = Future<void>(() async {
      if (!current()) return;
      try {
        await _configCoordinator.persistCachedConfigSnapshot(
          hasEligibleServers: subscription.concreteServerTags
              .difference(excluded.toSet())
              .isNotEmpty,
          isCurrent: current,
        );
        if (current()) _savedExclusionSnapshotKey = key;
      } catch (_) {
        if (current()) {
          _savedExclusionSnapshotKey = null;
          await _configCoordinator.invalidateCachedRuntimeConfig(
            isCurrent: current,
          );
        }
        rethrow;
      }
    });
    _pendingExclusionSnapshotKey = key;
    _pendingExclusionSnapshot = task;
    void clear() {
      if (identical(_pendingExclusionSnapshot, task)) {
        _pendingExclusionSnapshot = null;
        _pendingExclusionSnapshotKey = null;
      }
    }

    unawaited(
      task.then(
        (_) => clear(),
        onError: (Object error, StackTrace stack) => clear(),
      ),
    );
    return task;
  }

  Future<void> _showProxyExclusions() async {
    final navigator = _navigatorKey.currentState;
    if (navigator == null ||
        !await _ensureActiveSubscriptionHydratedForRuntime() ||
        !mounted) {
      return;
    }
    final editingSubscription = _activeSubscription;
    if (editingSubscription == null) return;
    final rules = await navigator.push<ProxyExclusionRules>(
      MaterialPageRoute(
        builder: (_) => ProxyExclusionsPage(
          subscription: editingSubscription,
          rules: _exclusionsFor(editingSubscription),
        ),
      ),
    );
    if (rules == null ||
        !mounted ||
        _activeSubscription?.id != editingSubscription.id ||
        !await _ensureActiveSubscriptionHydratedForRuntime() ||
        !mounted) {
      return;
    }
    final subscription = _activeSubscription;
    if (subscription == null || subscription.id != editingSubscription.id) {
      return;
    }
    final runtimeGeneration = _runtimeOperations.nativeRuntimeGeneration;
    if (_connected) {
      try {
        await _liveExclusionSync.synchronize(
          tags: rules.excludedTagsFor(subscription).toList(growable: false),
          runtimeGeneration: runtimeGeneration,
        );
      } catch (error) {
        AppLogStore.warning('proxy exclusions', 'Live policy rejected: $error');
        final context = _navigatorKey.currentContext;
        if (mounted && context != null && context.mounted) {
          _showAppSnackBar(
            AppLocalizations.of(context).proxyExclusionsApplyFailed,
          );
        }
        return;
      }
      if (!mounted ||
          _activeSubscription?.id != subscription.id ||
          _runtimeOperations.nativeRuntimeGeneration != runtimeGeneration) {
        return;
      }
    }
    final snapshotRevision = _activeSubscription?.payloadRevision;
    setState(() {
      _settings.proxyExclusionsByProfile = Map.unmodifiable({
        ..._settings.proxyExclusionsByProfile,
        subscription.id: rules,
      });
      _rebuildDerivedCaches();
    });
    _lastAppliedSettingsState = _currentSettingsState();
    final snapshotSelection = _proxySelection.generation;
    bool snapshotCurrent() =>
        mounted &&
        _activeSubscription?.id == subscription.id &&
        _activeSubscription?.payloadRevision == snapshotRevision &&
        _proxySelection.isCurrentGeneration(snapshotSelection) &&
        identical(_exclusionsFor(_activeSubscription), rules);
    try {
      await _persistState();
      if (!snapshotCurrent()) return;
      // Explicit Apply also repairs an externally invalidated next-start file.
      _savedExclusionSnapshotKey = null;
      await _persistExclusionSnapshot();
    } catch (error) {
      if (!snapshotCurrent()) return;
      _savedExclusionSnapshotKey = null;
      // Never leave a startable old policy behind after a failed refresh.
      await _configCoordinator.invalidateCachedRuntimeConfig(
        isCurrent: snapshotCurrent,
      );
      AppLogStore.warning(
        'proxy exclusions',
        'Saved config unavailable: $error',
      );
      final context = _navigatorKey.currentContext;
      if (mounted && context != null && context.mounted) {
        _showAppSnackBar(
          AppLocalizations.of(context).proxyExclusionsApplyFailed,
        );
      }
    }
  }

  bool get _legalAccepted => _acceptedLegalVersion == _requiredLegalVersion;

  AppSettingsController get _settings =>
      ref.read(appSettingsProvider).controller;

  SubscriptionCatalogState get _subscriptionCatalog =>
      ref.read(subscriptionCatalogProvider);

  List<Subscription> get _subscriptions => _subscriptionCatalog.subscriptions;
  set _subscriptions(List<Subscription> value) => ref
      .read(subscriptionCatalogProvider.notifier)
      .replaceSubscriptions(value);

  String get _activeProfileId => _subscriptionCatalog.activeProfileId;

  String get _selectedProxyTag => _subscriptionCatalog.selectedProxyTag;
  set _selectedProxyTag(String value) =>
      ref.read(subscriptionCatalogProvider.notifier).selectProxy(value);

  bool get _activeProfileRefreshInFlight =>
      _subscriptionCatalog.activeProfileRefreshing;
  set _activeProfileRefreshInFlight(bool value) => ref
      .read(subscriptionCatalogProvider.notifier)
      .setActiveProfileRefreshing(value);

  Subscription? get _activeSubscription =>
      _subscriptionCatalog.activeSubscription;

  AppProfileSummary? get _activeProfile {
    return _activeProfileCache;
  }

  Locale? get _locale =>
      _settings.localeCode == 'system' ? null : Locale(_settings.localeCode);
  ThemeMode get _themeMode => _settings.themeMode;
  AppThemePreference get _themePreference => _settings.themePreference;
  String get _accentColorHex => _settings.accentColorHex;
  bool get _memoryLimitEnabled => _settings.memoryLimitEnabled;
  bool get _memoryLimitWarningDismissed =>
      _settings.memoryLimitWarningDismissed;
  AppUpdateInstallMode get _updateInstallMode => _settings.updateInstallMode;
  AppUpdateChannel get _updateChannel => _settings.updateChannel;
  TlsFragmentationMode get _tlsFragmentationMode =>
      _settings.tlsFragmentationMode;
  bool get _allowUntrustedProxyCertificates =>
      _settings.allowUntrustedProxyCertificates;
  bool get _allowUntrustedSubscriptionCertificates =>
      _settings.allowUntrustedSubscriptionCertificates;
  bool get _hapticEnabled => _settings.hapticEnabled;
  bool get _statusNotificationEnabled => _settings.statusNotificationEnabled;
  NotificationTrafficDisplayMode get _notificationTrafficDisplayMode =>
      _settings.notificationTrafficDisplayMode;
  int get _notificationTrafficRefreshSeconds =>
      _settings.notificationTrafficRefreshSeconds;
  bool get _hideServerIp => _settings.hideServerIp;
  ProxySort get _proxySort => ProxySort.values.firstWhere(
    (value) => value.name == _settings.proxySort,
    orElse: () => ProxySort.source,
  );
  bool get _vpnInboundEnabled => _settings.vpnInboundEnabled;
  int get _vpnMtu => _settings.vpnMtu;
  bool get _vpnStrictRoute => _settings.vpnStrictRoute;
  bool get _vpnEnableIpv6 => _settings.vpnEnableIpv6;
  TunImplementationPreference get _vpnTunImplementation =>
      _settings.vpnTunImplementation;
  bool get _proxyInboundEnabled => _settings.proxyInboundEnabled;
  bool get _proxyAllowLan => _settings.proxyAllowLan;
  String get _proxyMixedListen => _settings.proxyMixedListen;
  int get _proxyMixedPort => _settings.proxyMixedPort;
  String get _proxyUsername => _settings.proxyUsername;
  String get _proxyPassword => _settings.proxyPassword;
  String get _dnsDirectResolver => _settings.dnsDirectResolver;
  String get _dnsProxyResolver => _settings.dnsProxyResolver;
  bool get _dnsSecureOnly => _settings.dnsSecureOnly;
  bool get _dnsDirectThroughProxy => _settings.dnsDirectThroughProxy;
  String get _urlTestUrl => _settings.urlTestUrl;
  int get _urlTestIntervalSeconds => _settings.urlTestIntervalSeconds;
  int get _urlTestTimeoutSeconds => _settings.urlTestTimeoutSeconds;
  int get _urlTestConcurrency => _settings.urlTestConcurrency;
  int get _urlTestUnavailableCheckIntervalSeconds =>
      _settings.urlTestUnavailableCheckIntervalSeconds;
  bool get _autoCheckServers => _settings.autoCheckServers;
  bool get _autoCheckNoticeAcknowledged =>
      _settings.autoCheckNoticeAcknowledged;
  int get _locationLookupLimit => _settings.locationLookupLimit;
  int get _locationLookupTimeoutSeconds =>
      _settings.locationLookupTimeoutSeconds;
  int get _locationLookupConcurrency => _settings.locationLookupConcurrency;
  bool get _blockLeaks => _settings.blockLeaks;
  bool get _adBlockEnabled => _settings.adBlockEnabled;
  bool get _useRussiaRouteData => _settings.useRussiaRouteData;
  TrafficRulePreset get _trafficRulePreset => _settings.trafficRulePreset;
  bool get _bypassLocalNetwork => _settings.bypassLocalNetwork;
  SplitRoutingMode get _splitRoutingMode => _splitRoutingTemporarilyDisabled
      ? SplitRoutingMode.disabled
      : _settings.splitRoutingMode;
  List<String> get _splitRoutingPackages => _splitRoutingTemporarilyDisabled
      ? const <String>[]
      : _settings.splitRoutingPackages;
  String get _singBoxLogLevel => _settings.singBoxLogLevel;
  bool get _experimentalTcpFastOpen => _settings.experimentalTcpFastOpen;
  bool get _experimentalTcpMultiPath => _settings.experimentalTcpMultiPath;
  bool get _experimentalInterruptExistingConnections =>
      _settings.experimentalInterruptExistingConnections;
  bool get _experimentalUrlTestStrictTolerance =>
      _settings.experimentalUrlTestStrictTolerance;
  bool get _experimentalFakeIpEnabled => _settings.experimentalFakeIpEnabled;

  bool get _urlTestInFlight =>
      _urlTestInFlightNotifier.value ||
      ref.read(proxyLatencySessionProvider).running;

  bool get _checkingAllServers =>
      (_latencyCoordinator.kind == LatencySessionKind.full &&
          !_latencyCoordinator.isPartialSession) ||
      (_offlineUrlTestPreparing && _offlineUrlTestRequests.checkingAll) ||
      (_offlineUrlTestSession?.isUserSweep == true &&
          _offlineUrlTestSession?.isTerminal == false);

  bool get _offlineUrlTestPreparing =>
      _offlineUrlTestPreparingGeneration == _offlineStartGeneration;

  bool _latencyCheckingForTag(String tag) =>
      _latencyCoordinator.isChecking(tag) ||
      (_offlineUrlTestPreparing && _offlineUrlTestRequests.isChecking(tag)) ||
      (_offlineUrlTestSession?.isChecking(tag) ?? false);

  int? get _lowestLatency => _proxyRuntime.lowestLatency;
  set _lowestLatency(int? value) => _proxyRuntime.lowestLatency = value;

  String? get _runtimeLowestOutboundTag =>
      _proxyRuntime.runtimeLowestOutboundTag;
  set _runtimeLowestOutboundTag(String? value) =>
      _proxyRuntime.runtimeLowestOutboundTag = value;

  Map<String, String> get _runtimeLowestSelections =>
      _proxyRuntime.runtimeLowestSelections;

  Map<String, int> get _runtimeLatencies => _proxyRuntime.runtimeLatencies;

  Set<String> get _unavailableLatencyTags =>
      _proxyRuntime.unavailableLatencyTags;

  Set<String> get _invalidatedLatencyTags =>
      _proxyRuntime.invalidatedLatencyTags;

  Map<String, String> get _latencyErrors => _proxyRuntime.latencyErrors;

  Map<String, int> get _latencyFailureCounts =>
      _proxyRuntime.latencyFailureCounts;

  Map<String, String> get _runtimeGroupSelections =>
      _proxyRuntime.runtimeGroupSelections;

  int? _effectiveOutboundLatency(Outbound outbound) {
    if (_proxyRuntime.isLatencyInvalidated(outbound.tag)) {
      return null;
    }
    return _runtimeLatencies[outbound.tag] ?? outbound.info.latestPing;
  }

  bool get _markAllServersRussia =>
      _activeSubscription?.markAllServersRussia ?? false;

  String? _runtimeLowestOutboundTagFor(String lowestTag) {
    return _proxyRuntime.runtimeLowestOutboundTagFor(lowestTag);
  }

  String? _activeRuntimeLowestOutboundTag() {
    if (!isLowestProxyTag(_selectedProxyTag)) {
      return null;
    }
    final tag = _runtimeLowestOutboundTagFor(_selectedProxyTag);
    if (tag != null && tag.isNotEmpty) {
      return tag;
    }
    return null;
  }

  Outbound? _lowestSelectedOutbound(
    String lowestTag,
    Iterable<Outbound> visibleOutbounds,
  ) {
    final runtimeSelectedTag = _runtimeLowestOutboundTagFor(lowestTag);
    if (runtimeSelectedTag != null && runtimeSelectedTag.isNotEmpty) {
      final selectedGroup = _activeGroupByTagLookup[runtimeSelectedTag];
      final effectiveTag = selectedGroup == null
          ? runtimeSelectedTag
          : resolveRuntimeGroupLeaf(
              _activeGroupByTagLookup,
              selectedGroup.tag,
              _runtimeGroupSelections,
            );
      if (effectiveTag != null &&
          effectiveTag.isNotEmpty &&
          !_unavailableLatencyTags.contains(effectiveTag) &&
          !_latencyErrors.containsKey(effectiveTag)) {
        final cached = _activeOutboundByTagLookup[effectiveTag];
        if (cached != null) {
          return cached;
        }
        for (final outbound in visibleOutbounds) {
          if (outbound.tag == effectiveTag) {
            return outbound;
          }
        }
      }
    }
    return null;
  }

  void _setActiveGroupChildrenCache(
    Map<String, List<AppProxySummary>> children,
  ) {
    _activeGroupChildrenByTagCache = children;
    if (children.isEmpty) _proxySummariesByTagCache = const {};
    _latencyChildMembershipGeneration++;
  }

  void _rebuildDerivedCaches() {
    _syncLiveExclusionPolicy();
    ++_derivedCacheBuildGeneration;
    final subscription = _activeSubscription;
    if (subscription == null) {
      _derivedCacheBuildTimer?.cancel();
      _derivedCacheBuildTimer = null;
      _proxyCacheBuildCoordinator.cancelPending();
      _activeProfileCache = null;
      _displayProxyCache = null;
      _activeProxiesCache = const [];
      _groupCountryCodesCache = const {};
      _setActiveGroupChildrenCache(const <String, List<AppProxySummary>>{});
      _activeTopLevelProxiesCount = 0;
      _fullProxyListCacheReady = false;
      _fullProxyListCacheRequested = false;
      _publishProxyRuntimeVisualStates();
      _publishTrafficDashboardSnapshot();
      unawaited(_syncQuickSettingsTileLabel());
      return;
    }
    if (!_fullProxyListCacheRequested) {
      _refreshHomeProxyCache();
      return;
    }
    _derivedCacheBuildTimer?.cancel();
    _derivedCacheBuildTimer = Timer(
      _derivedCacheBuildDebounce,
      _runDerivedCacheBuild,
    );
  }

  void _runDerivedCacheBuild() {
    _derivedCacheBuildTimer?.cancel();
    _derivedCacheBuildTimer = null;
    final buildScope = _fullProxyListCacheRequested
        ? ProxyCacheBuildScope.full
        : ProxyCacheBuildScope.home;
    if (!_proxyCacheBuildCoordinator.beginOrQueue(buildScope)) {
      return;
    }
    final subscription = _activeSubscription;
    if (subscription == null) {
      _proxyCacheBuildCoordinator.complete();
      unawaited(_proxyPresentationSnapshots.get(null));
      _activeProfileCache = null;
      _displayProxyCache = null;
      _activeProxiesCache = const [];
      _groupCountryCodesCache = const {};
      _setActiveGroupChildrenCache(const <String, List<AppProxySummary>>{});
      _activeTopLevelProxiesCount = 0;
      _fullProxyListCacheReady = false;
      _fullProxyListCacheRequested = false;
      _publishProxyRuntimeVisualStates();
      _publishTrafficDashboardSnapshot();
      unawaited(_syncQuickSettingsTileLabel());
      return;
    }

    final generation = _derivedCacheBuildGeneration;
    final buildFullProxyList = buildScope == ProxyCacheBuildScope.full;
    unawaited(() async {
      ProxyCacheBuildScope? pendingScope;
      final buildStopwatch = Stopwatch()..start();
      try {
        final input = await _currentProxyCacheBuildInput(subscription);
        final result = buildFullProxyList
            ? await buildProxyCacheInBackground(input)
            : await buildHomeProxyCacheInBackground(input);
        if (mounted && generation == _derivedCacheBuildGeneration) {
          final applyStopwatch = Stopwatch()..start();
          setState(() {
            if (!_exclusionsFor(subscription).hasActiveExclusions) {
              _proxyServerCatalog.seed(subscription, result.concreteServerTags);
            }
            _activeProfileCache = result.activeProfile;
            _displayProxyCache = result.displayProxy;
            _activeProxiesCache = result.activeProxies;
            _groupCountryCodesCache = result.groupCountryCodes;
            _setActiveGroupChildrenCache(result.groupChildrenByTag);
            _proxySummariesByTagCache = result.summariesByTag;
            _activeTopLevelProxiesCount = result.totalTopLevelProxyCount;
            _fullProxyListCacheReady = result.includesFullProxyList;
            _fullProxyListCacheRequested = result.includesFullProxyList;
          });
          _publishProxyRuntimeVisualStates();
          _publishTrafficDashboardSnapshot();
          _preloadProxyFlags();
          unawaited(_syncQuickSettingsTileLabel());
          if (buildFullProxyList && result.totalTopLevelProxyCount >= 500) {
            AppLogStore.info(
              'proxy cache',
              'full build rows=${result.totalTopLevelProxyCount} '
                  'prepareElapsedMs=${buildStopwatch.elapsedMilliseconds - applyStopwatch.elapsedMilliseconds} '
                  'workerMs=${result.workerElapsed.inMilliseconds} '
                  'applyUiMs=${applyStopwatch.elapsedMilliseconds}',
            );
          }
          if (buildFullProxyList && !_proxyPanelOpen) {
            _scheduleProxyListCacheRelease();
          }
        }
      } catch (error, stackTrace) {
        AppLogStore.warning(
          'proxy cache',
          'build failed scope=${buildFullProxyList ? 'full' : 'home'} '
              'generation=$generation error=$error',
        );
        AppLogStore.debug('proxy cache', stackTrace.toString());
        if (mounted &&
            buildFullProxyList &&
            generation == _derivedCacheBuildGeneration) {
          _fullProxyListCacheRequested = false;
        }
      } finally {
        pendingScope = _proxyCacheBuildCoordinator.complete();
      }
      if (!mounted) {
        return;
      }
      if (pendingScope != null) {
        if (pendingScope == ProxyCacheBuildScope.full &&
            _fullProxyListCacheRequested &&
            !_fullProxyListCacheReady) {
          _runDerivedCacheBuild();
          return;
        }
        _derivedCacheBuildTimer?.cancel();
        _derivedCacheBuildTimer = Timer(
          _derivedCacheBuildDebounce,
          _runDerivedCacheBuild,
        );
      }
    }());
  }

  void _refreshHomeProxyCache() {
    if (_activeSubscription == null) {
      return;
    }
    _runDerivedCacheBuild();
  }

  void _ensureFullProxyListCache() {
    _cancelScheduledProxyListCacheRelease();
    if (_activeSubscription == null ||
        _fullProxyListCacheReady ||
        _fullProxyListCacheRequested) {
      return;
    }
    setState(() {
      _fullProxyListCacheRequested = true;
      ++_derivedCacheBuildGeneration;
    });
    _runDerivedCacheBuild();
  }

  void _cancelScheduledProxyListCacheRelease() {
    _proxyListCacheReleaseTimer?.cancel();
    _proxyListCacheReleaseTimer = null;
  }

  void _scheduleProxyListCacheRelease() {
    _cancelScheduledProxyListCacheRelease();
    if (_tabbedProxyListRetained) return;
    if (!_fullProxyListCacheReady || !_isLargeProxyListCache) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _proxyPanelOpen || _tabbedProxyListRetained) {
        return;
      }
      _proxyRuntimeVisualStates.pruneUnobserved(
        additionalPinnedTags: [?_displayProxyCache?.tag],
      );
    });
    final releaseDelay =
        _fullProxyListCachedRowCount >= _veryLargeProxyListCacheReleaseThreshold
        ? _veryLargeProxyListCacheReleaseDelay
        : _largeProxyListCacheReleaseDelay;
    _proxyListCacheReleaseTimer = Timer(releaseDelay, () {
      _proxyListCacheReleaseTimer = null;
      if (!mounted ||
          _proxyPanelOpen ||
          _tabbedProxyListRetained ||
          _proxyPanelInteractionActive) {
        return;
      }
      _releaseFullProxyListCache(reason: 'panel_closed');
    });
  }

  bool get _isLargeProxyListCache {
    return _fullProxyListCachedRowCount >= _largeProxyListCacheReleaseThreshold;
  }

  int get _fullProxyListCachedRowCount {
    var childRows = 0;
    for (final children in _activeGroupChildrenByTagCache.values) {
      childRows += children.length;
    }
    return max(
      _activeTopLevelProxiesCount,
      max(_activeProxiesCache.length, childRows),
    );
  }

  bool _releaseFullProxyListCache({required String reason}) {
    if (!_isLargeProxyListCache ||
        (!_fullProxyListCacheReady && !_fullProxyListCacheRequested)) {
      return false;
    }
    _cancelScheduledProxyListCacheRelease();
    ++_derivedCacheBuildGeneration;
    _derivedCacheBuildTimer?.cancel();
    _derivedCacheBuildTimer = null;
    _proxyCacheBuildCoordinator.cancelPending();
    final proxyRows = _activeProxiesCache.length;
    unawaited(_proxyPresentationSnapshots.releaseStrongReference());
    final groupRows = _activeGroupChildrenByTagCache.values.fold<int>(
      0,
      (total, children) => total + children.length,
    );
    setState(() {
      _activeProxiesCache = const <AppProxySummary>[];
      _setActiveGroupChildrenCache(const <String, List<AppProxySummary>>{});
      _fullProxyListCacheReady = false;
      _fullProxyListCacheRequested = false;
    });
    _publishProxyRuntimeVisualStates();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _proxyRuntimeVisualStates.pruneUnobserved(
        additionalPinnedTags: [?_displayProxyCache?.tag],
      );
    });
    AppLogStore.info(
      'memory cleanup',
      'reason=$reason releasedProxyRows=$proxyRows '
          'releasedGroupRows=$groupRows',
    );
    return true;
  }

  final _proxyPresentationSnapshots = ProxyPresentationSnapshotCache();

  Future<ProxyCacheBuildInput> _currentProxyCacheBuildInput(
    Subscription? subscription,
  ) async {
    final snapshot = await _proxyPresentationSnapshots.get(
      _eligibleSubscription(subscription),
    );
    return ProxyCacheBuildInput(
      subscription: snapshot,
      selectedProxyTag: _selectedProxyTag,
      lowestLatency: _lowestLatency,
      runtimeLowestOutboundTag: _runtimeLowestOutboundTag,
      runtimeLowestSelections: Map<String, String>.from(
        _runtimeLowestSelections,
      ),
      urlTestInFlight: _checkingAllServers,
      runtimeLatencies: Map<String, int>.from(_runtimeLatencies),
      unavailableLatencyTags: Set<String>.from(_unavailableLatencyTags),
      latencyErrors: Map<String, String>.from(_latencyErrors),
      runtimeGroupSelections: Map<String, String>.from(_runtimeGroupSelections),
      markAllServersRussia: subscription?.markAllServersRussia ?? false,
    );
  }

  AppProxySummary? get _displayProxy {
    var proxy = _displayProxyCache;
    if (!_connected && _userExcludedTags.contains(_selectedProxyTag)) {
      proxy = _displayProxyForSelectedTag(_selectedProxyTag) ?? proxy;
    }
    if (_connected && _userExcludedTags.isNotEmpty) {
      final actual = _currentResolvedActiveOutbound();
      if (actual != null && _userExcludedTags.contains(actual.tag)) {
        final group = _subscriptionGroupForTag(_selectedProxyTag);
        if (group != null) {
          proxy = _displaySummaryForGroup(group);
        } else if (isLowestProxyTag(_selectedProxyTag)) {
          final leaf = _displaySummaryForOutbound(actual);
          proxy = leaf.copyWith(
            tag: _selectedProxyTag,
            displayName: lowestProxyDisplayName(
              _selectedProxyTag,
              leaf.displayName,
            ),
            selectedChildTag: actual.tag,
            selectedChildName: leaf.displayName,
          );
        } else {
          proxy = _displaySummaryForOutbound(actual);
        }
      }
    }
    if (!Platform.isAndroid ||
        proxy == null ||
        !_connected ||
        (!_proxySelection.hasPendingRuntimeSelection &&
            !_proxySelection.runtimeSelectionUnconfirmed)) {
      return proxy;
    }
    return proxy.copyWith(ip: '', ipChecking: false, latencyFresh: false);
  }

  List<AppProxySummary> get _activeProxies {
    return _activeProxiesCache;
  }

  Map<String, List<AppProxySummary>> get _activeGroupChildrenByTag {
    return _activeGroupChildrenByTagCache;
  }

  ProxyRuntimeVisualState _runtimeVisualStateFor(AppProxySummary proxy) {
    final selecting =
        _connected &&
        _proxySelection.pendingRuntimeSelectTag != null &&
        _proxySelection.pendingRuntimeSelectTag == proxy.tag;
    return ProxyRuntimeVisualState(
      presentation: proxy,
      latency: proxy.latency,
      latencyFresh: proxy.latencyFresh,
      latencyChecking: proxy.latencyChecking,
      latencyUnavailable: proxy.latencyUnavailable,
      latencyError: proxy.latencyError,
      networkUnavailable:
          _connected &&
          _runtimeOperations.networkStateKnown &&
          !_runtimeOperations.networkUsable,
      highlighted: proxy.highlighted,
      selecting: selecting,
      selectionUnconfirmed:
          _connected &&
          _proxySelection.runtimeSelectionUnconfirmed &&
          proxy.tag == _selectedProxyTag,
    );
  }

  void _publishProxyRuntimeVisualStates() {
    final displayProxy = _displayProxyCache;
    _proxyRuntimeVisualStates.replaceResolver(
      _runtimeVisualStateForTag,
      pinnedTags: [if (displayProxy != null) displayProxy.tag],
    );
  }

  ProxyRuntimeVisualState? _runtimeVisualStateForTag(String tag) {
    final proxy =
        (_displayProxyCache?.tag == tag ? _displayProxyCache : null) ??
        _proxySummariesByTagCache[tag] ??
        _displayProxyForSelectedTag(tag);
    if (proxy == null) {
      return null;
    }
    return _runtimeVisualStateFor(
      _withRuntimeProxyState(proxy, _proxySummariesByTagCache),
    );
  }

  void _publishProxyRuntimeVisualStatesForTags(
    Iterable<String> tags, {
    bool notifyRevision = false,
  }) {
    _proxyRuntimeVisualStates.refreshTags(tags, notifyRevision: notifyRevision);
  }

  void _publishProxyRuntimeVisualStatesForUrlTestTags(Iterable<String> tags) {
    final directTags = tags
        .map((tag) => tag.trim())
        .where((tag) => tag.isNotEmpty)
        .toSet();
    if (directTags.isEmpty) {
      return;
    }
    final displayProxy = _displayProxyCache;
    final activeOutboundTag = _connected
        ? _currentResolvedActiveOutboundTag()
        : null;
    final affectsDisplay =
        displayProxy != null &&
        (directTags.contains(displayProxy.tag) ||
            directTags.contains(displayProxy.selectedChildTag) ||
            directTags.contains(activeOutboundTag));
    if (!_fullProxyListCacheReady) {
      if (_providerMemberPickerOpen) {
        _publishProxyRuntimeVisualStatesForTags(
          directTags,
          notifyRevision: false,
        );
      }
      if (displayProxy == null) {
        return;
      }
      if (affectsDisplay || isLowestProxyTag(displayProxy.tag)) {
        _publishProxyRuntimeVisualStatesForTags([
          displayProxy.tag,
        ], notifyRevision: false);
        _scheduleProxyVisualRevision();
        _scheduleVpnNotificationSync();
      }
      return;
    }
    if (!identical(
          _latencyDependencyGroupSource,
          _activeSubscription?.groups,
        ) ||
        _latencyDependencyChildGeneration !=
            _latencyChildMembershipGeneration) {
      _ensureActiveLookupCaches();
      final groups = <String, Set<String>>{};
      for (final entry in _activeGroupByTagLookup.entries) {
        groups[entry.key] = entry.value.outboundTags.toSet();
      }
      for (final entry in _activeGroupChildrenByTagCache.entries) {
        groups
            .putIfAbsent(entry.key, () => <String>{})
            .addAll(entry.value.map((child) => child.tag));
      }
      _latencyDependencyIndex = LatencyDependencyIndex(groups);
      _latencyDependencyGroupSource = _activeSubscription?.groups;
      _latencyDependencyChildGeneration = _latencyChildMembershipGeneration;
    }
    final affectedTags = _latencyDependencyIndex!.affectedTags(directTags)
      ..add(lowestProxyTag);
    if (affectsDisplay) {
      affectedTags.add(displayProxy.tag);
    }
    _publishProxyRuntimeVisualStatesForTags(
      affectedTags,
      notifyRevision: false,
    );
    _scheduleProxyVisualRevision();
    if (displayProxy != null && affectedTags.contains(displayProxy.tag)) {
      _scheduleVpnNotificationSync();
    }
  }

  void _scheduleProxyVisualRevision() {
    if (_proxyVisualRevisionDebounceTimer?.isActive ?? false) return;
    _proxyVisualRevisionDebounceTimer = Timer(
      const Duration(milliseconds: 150),
      () {
        if (!mounted) return;
        _proxyRuntimeVisualStates.notifyRevision();
      },
    );
  }

  Future<bool> _networkInterfaceUsable({String reason = 'dart_check'}) async {
    try {
      final lastNetworkEvent = _lastRuntimeNetworkEventGeneration;
      final state = await _singboxRuntime.getNetworkInterfaceState();
      if (!mounted) return false;
      if (Platform.isAndroid &&
          (state.generation < _networkInterfaceGeneration ||
              (lastNetworkEvent != _lastRuntimeNetworkEventGeneration &&
                  state.generation == _networkInterfaceGeneration))) {
        return _runtimeOperations.networkUsable;
      }
      final wasUsable = _runtimeOperations.networkUsable;
      _networkInterfaceGeneration = state.generation;
      _runtimeOperations.updateNetwork(
        generation: state.generation,
        usable: state.usable,
      );
      if (mounted) {
        _serverConnectionInfo.value = _currentServerConnectionInfo();
        ref
            .read(vpnRuntimeStateProvider.notifier)
            .updateNetwork(generation: state.generation, usable: state.usable);
      }
      if (wasUsable != state.usable) {
        _applyRuntimeStateToDerivedCaches();
      }
      return state.usable;
    } catch (error) {
      AppLogStore.warning(
        'network',
        'failed to query network interface reason=$reason error=$error',
      );
      return false;
    }
  }

  Future<void> _refreshRuntimeDiagnosticsNetworkState() async {
    final wasReady = _runtimeOperations.diagnosticsReady;
    final usable = await _networkInterfaceUsable(reason: 'runtime_readiness');
    if (!mounted || !usable || _runtimeTransitionInProgress || !_connected) {
      return;
    }
    if (!wasReady && _runtimeOperations.diagnosticsReady) {
      _onRuntimeDiagnosticsReady();
    }
  }

  void _handleRuntimeLogIssue(String reason, String message) {
    if (_splitRoutingResetSession.pending ||
        !mounted ||
        !_connected ||
        !_foregroundLifecycleActive ||
        _runtimeTransitionInProgress) {
      return;
    }
    final now = DateTime.now();
    final issue = _networkRecovery.registerInterfaceIssue(now);
    if (!issue.shouldScheduleRecovery) {
      return;
    }
    final shortMessage = message.length > 180
        ? message.substring(0, 180)
        : message;
    AppLogStore.warning(
      'network',
      'runtime_interface_issue_detected reason=$reason count=${issue.issueCount} '
          'selected=$_selectedProxyTag message=$shortMessage',
    );
    _scheduleNetworkRecovery(
      reason: reason,
      networkGeneration: _networkInterfaceGeneration,
      forceRestartOnDecision: true,
    );
  }

  void _scheduleNetworkRecovery({
    required String reason,
    required int networkGeneration,
    bool forceRestartOnDecision = false,
  }) {
    if (!mounted ||
        !_connected ||
        !_foregroundLifecycleActive ||
        _runtimeTransitionInProgress) {
      return;
    }
    _networkRecovery.scheduleDecision(
      forceRestartOnDecision: forceRestartOnDecision,
      onReady: (generation) {
        unawaited(
          _decideNetworkRecovery(
            reason: reason,
            generation: generation,
            networkGeneration: networkGeneration,
          ),
        );
      },
    );
    if (!forceRestartOnDecision) {
      AppLogStore.debug(
        'network',
        'network change observed without forced recovery reason=$reason '
            'networkGeneration=$networkGeneration',
      );
      return;
    }
  }

  Future<void> _decideNetworkRecovery({
    required String reason,
    required int generation,
    required int networkGeneration,
  }) async {
    bool isCurrent() =>
        mounted &&
        _networkRecovery.isCurrentDecision(generation) &&
        networkGeneration == _networkInterfaceGeneration &&
        _connected &&
        _foregroundLifecycleActive &&
        !_runtimeTransitionInProgress;

    if (!isCurrent()) return;
    final usable = await _networkInterfaceUsable(
      reason: 'network_recovery_decision',
    );
    if (!isCurrent()) return;
    if (!usable) {
      AppLogStore.warning(
        'network',
        'recovery skipped reason=$reason networkGeneration=$networkGeneration '
            'selected=$_selectedProxyTag error=no_interface',
      );
      return;
    }
    if (!_networkRecovery.canRestart(DateTime.now())) {
      AppLogStore.warning(
        'network',
        'recovery restart suppressed reason=$reason '
            'networkGeneration=$networkGeneration selected=$_selectedProxyTag',
      );
      return;
    }
    _networkRecovery.recordRestart(DateTime.now());
    _groupUrlTestScheduler.cancel();
    _latencyCoordinator.cancel();
    AppLogStore.warning(
      'network',
      'recovery_restart reason=$reason '
          'networkGeneration=$networkGeneration selected=$_selectedProxyTag '
          'source=runtime_interface_errors',
    );
    await _configCoordinator.emitCurrentConfigLogAsync(
      'network recovery restart ($reason)',
      restartRuntime: true,
    );
  }

  void _preloadProxyFlags() {
    final codes = <String>{};
    var inspectedRows = 0;
    void addCode(String countryCode) {
      if (inspectedRows >= _maximumPreloadedProxyFlags) {
        return;
      }
      inspectedRows++;
      final code = CountryFlagBadge.circleFlagCodeFor(countryCode);
      if (code != null) {
        codes.add(code);
      }
    }

    // Favour the active card and the first visible proxy rows. The rest are
    // loaded by their own lazy widgets when the user scrolls, rather than
    // keeping every distinct flag in a very large subscription decoded.
    if (_displayProxyCache case final displayProxy?) {
      addCode(displayProxy.countryCode);
    }
    for (final proxy in _activeProxiesCache) {
      addCode(proxy.countryCode);
      if (inspectedRows >= _maximumPreloadedProxyFlags) {
        break;
      }
    }
    if (inspectedRows < _maximumPreloadedProxyFlags) {
      preloadChildren:
      for (final children in _activeGroupChildrenByTagCache.values) {
        for (final proxy in children) {
          addCode(proxy.countryCode);
          if (inspectedRows >= _maximumPreloadedProxyFlags) {
            break preloadChildren;
          }
        }
      }
    }
    if (codes.isEmpty || setEquals(codes, _preloadedProxyFlagCodes)) {
      return;
    }
    _preloadedProxyFlagCodes = codes;
    unawaited(CountryFlagBadge.preload(codes));
  }

  Outbound? _outboundForProxyTag(String tag) {
    final subscription = _activeSubscription;
    if (subscription == null) {
      return null;
    }
    for (final outbound in subscription.outbounds) {
      if (outbound.tag == tag && !outbound.info.deleted) {
        return outbound;
      }
    }
    return null;
  }

  Future<List<AppProfileSummary>> _loadProxyChainTargetSources() async {
    final activeId = _activeProfileId;
    final sources = _subscriptions
        .map(
          (subscription) => AppProfileSummary(
            id: subscription.id,
            name: subscription.name.trim().isEmpty
                ? 'Unnamed'
                : subscription.name.trim(),
            consumed: subscription.info?.consumed.toDouble() ?? 0,
            total: subscription.info?.total?.toDouble() ?? 0,
            remainingDays: subscription.info?.remainingDays,
            outboundsCount: subscription.outbounds.isEmpty
                ? max(0, subscription.cachedVisibleProxyCount)
                : subscription.outbounds
                      .where((outbound) => !outbound.info.deleted)
                      .where((outbound) => !_isGroupOnlyOutbound(outbound))
                      .length,
            sourceLabel: '',
          ),
        )
        .toList(growable: false);
    sources.sort((a, b) {
      if (a.id == activeId) return -1;
      if (b.id == activeId) return 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return sources;
  }

  Future<List<AppProxySummary>> _loadProxyChainTargetsForSource(
    String subscriptionId,
  ) async {
    final normalizedId = subscriptionId.trim();
    if (normalizedId.isEmpty) {
      return const [];
    }
    List<AppProxySummary> availableTargets(List<AppProxySummary> targets) {
      if (!mounted) return const [];
      final used = _activeSubscription?.proxyChainTargetTagsFor(normalizedId);
      if (used == null || used.isEmpty) return targets;
      final usedRefs = {
        for (final tag in used) proxyChainTargetRef(normalizedId, tag),
      };
      return targets
          .where((target) => !usedRefs.contains(target.tag))
          .toList(growable: false);
    }

    final metadata = _subscriptions
        .where((subscription) => subscription.id == normalizedId)
        .firstOrNull;
    if (metadata == null) return const [];
    final cached = _proxyChainTargetSourceCache.remove(normalizedId);
    if (cached != null &&
        cached.showGroupMembers == metadata.showGroupMembers &&
        cached.payloadRevision == metadata.payloadRevision) {
      _proxyChainTargetSourceCache[normalizedId] = cached;
      return availableTargets(cached.targets);
    }
    final subscription = metadata.outbounds.isNotEmpty
        ? metadata
        : await SubscriptionStore.withPayloadInBackground(metadata);
    final targets = proxyChainExitChoices(subscription)
        .map(
          (choice) => _proxyChainTargetSummary(
            subscriptionId: normalizedId,
            outbound: choice.outbound,
            name: choice.name,
          ),
        )
        .toList(growable: false);
    _proxyChainTargetSourceCache.remove(normalizedId);
    _proxyChainTargetSourceCache[normalizedId] = (
      showGroupMembers: subscription.showGroupMembers,
      payloadRevision: subscription.payloadRevision,
      targets: targets,
    );
    while (_proxyChainTargetSourceCache.length >
        _proxyChainTargetSourceCacheMaximumEntries) {
      _proxyChainTargetSourceCache.remove(
        _proxyChainTargetSourceCache.keys.first,
      );
    }
    return availableTargets(targets);
  }

  AppProxySummary _proxyChainTargetSummary({
    required String subscriptionId,
    required Outbound outbound,
    required String name,
  }) {
    final protocolLabel = outboundProtocolLabel(outbound);
    final endpointLabel = _endpointLabel(outbound);
    return AppProxySummary(
      tag: proxyChainTargetRef(subscriptionId, outbound.tag),
      displayName: name.isEmpty ? outbound.tag : name,
      countryCode: outboundDisplayCountryCode(
        outbound,
        markAllServersRussia: false,
      ),
      type: outbound.type,
      server: outbound.server,
      port: outbound.port,
      detailText: '$protocolLabel · $endpointLabel',
      ip: outbound.info.externalIp?.trim() ?? '',
      latency: outbound.info.latestPing,
      latencyFresh: false,
      latencyChecking: false,
      latencyUnavailable: false,
      latencyError: null,
      protocolLabel: protocolLabel,
      endpointLabel: endpointLabel,
    );
  }

  Future<({String subscriptionId, Outbound outbound, String name})?>
  _resolveProxyChainTarget(String targetRef) async {
    final normalized = targetRef.trim();
    if (normalized.isEmpty) {
      return null;
    }
    final separator = normalized.indexOf('\n');
    final subscriptionId = separator < 0
        ? _activeProfileId
        : normalized.substring(0, separator).trim();
    final outboundTag = normalized.substring(separator + 1).trim();
    final metadata = _subscriptions
        .where((subscription) => subscription.id == subscriptionId)
        .firstOrNull;
    if (metadata == null) return null;
    final subscription = metadata.outbounds.isNotEmpty
        ? metadata
        : await SubscriptionStore.getInBackground(metadata.id);
    if (subscription == null) return null;
    for (final choice in proxyChainExitChoices(subscription)) {
      if (choice.outbound.tag == outboundTag) {
        return (
          subscriptionId: subscriptionId,
          outbound: choice.outbound,
          name: choice.name.isEmpty ? outboundTag : choice.name,
        );
      }
    }
    return null;
  }

  SubscriptionProxyChain? _proxyChainForTag(String tag) {
    final subscription = _activeSubscription;
    if (subscription == null) {
      return null;
    }
    final normalizedTag = tag.trim();
    for (final chain in subscription.proxyChains) {
      if (chain.tag == normalizedTag) {
        return chain;
      }
    }
    return null;
  }

  bool _isProxyChainTag(String tag) => _proxyChainForTag(tag) != null;

  void _applyProxyCacheBuildResult(ProxyCacheBuildResult result) {
    final source = _activeSubscription;
    if (source != null && !_exclusionsFor(source).hasActiveExclusions) {
      _proxyServerCatalog.seed(source, result.concreteServerTags);
    }
    ++_derivedCacheBuildGeneration;
    _derivedCacheBuildTimer?.cancel();
    _derivedCacheBuildTimer = null;
    _proxyCacheBuildCoordinator.cancelPending();
    _activeProfileCache = result.activeProfile;
    _displayProxyCache = result.displayProxy;
    _activeProxiesCache = result.activeProxies;
    _groupCountryCodesCache = result.groupCountryCodes;
    _setActiveGroupChildrenCache(result.groupChildrenByTag);
    _proxySummariesByTagCache = result.summariesByTag;
    _activeTopLevelProxiesCount = result.totalTopLevelProxyCount;
    _fullProxyListCacheReady = result.includesFullProxyList;
    _fullProxyListCacheRequested = result.includesFullProxyList;
    _updateUrlTestProgress(resetCounter: false);
    _publishProxyRuntimeVisualStates();
    _publishTrafficDashboardSnapshot();
    _preloadProxyFlags();
    _showWireGuardUnsupportedNoticeIfNeeded(result);
  }

  void _showWireGuardUnsupportedNoticeIfNeeded(ProxyCacheBuildResult result) {
    final subscriptionId = result.activeProfile?.id;
    if (subscriptionId == null || result.unsupportedWireGuardCount == 0) {
      return;
    }
    if (_lastWireGuardWarningSubscriptionId == subscriptionId) {
      return;
    }
    _lastWireGuardWarningSubscriptionId = subscriptionId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _activeProfileId != subscriptionId) {
        return;
      }
      final context = _navigatorKey.currentContext;
      if (context == null) {
        return;
      }
      AppNotice.show(
        context,
        AppLocalizations.of(context).wireGuardUnsupportedMessage,
        tone: AppNoticeTone.warning,
      );
    });
  }

  void _applyMetadataActiveProfile(
    List<Subscription> subscriptions,
    String activeSubscriptionId, {
    required bool clearProxyCache,
  }) {
    Subscription? activeSubscription;
    for (final subscription in subscriptions) {
      if (subscription.id == activeSubscriptionId) {
        activeSubscription = subscription;
        break;
      }
    }
    _activeProfileCache = activeSubscription == null
        ? null
        : _metadataProfileSummary(activeSubscription);
    _updateUrlTestProgress(resetCounter: false);
    _publishTrafficDashboardSnapshot();
    if (!clearProxyCache) {
      return;
    }
    ++_derivedCacheBuildGeneration;
    _derivedCacheBuildTimer?.cancel();
    _derivedCacheBuildTimer = null;
    _proxyCacheBuildCoordinator.cancelPending();
    _displayProxyCache = null;
    _activeProxiesCache = const [];
    _groupCountryCodesCache = const {};
    _setActiveGroupChildrenCache(const <String, List<AppProxySummary>>{});
    _activeTopLevelProxiesCount = 0;
    _fullProxyListCacheReady = false;
    _fullProxyListCacheRequested = false;
    _publishProxyRuntimeVisualStates();
    _publishTrafficDashboardSnapshot();
  }

  AppProfileSummary _metadataProfileSummary(Subscription subscription) {
    final info = subscription.info;
    return AppProfileSummary(
      id: subscription.id,
      name: subscription.name,
      consumed: info?.consumed.toDouble() ?? 0,
      total: info?.total?.toDouble() ?? 0,
      remainingDays: info?.remainingDays,
      outboundsCount: subscription.outbounds.isNotEmpty
          ? subscription.concreteServerCount
          : max(0, subscription.cachedVisibleProxyCount),
      sourceLabel: '',
    );
  }

  void _applyRuntimeStateToDerivedCaches() {
    if (_activeProxiesCache.isEmpty && _displayProxyCache == null) {
      return;
    }
    final currentDisplay = _displayProxyCache;
    _displayProxyCache = currentDisplay == null
        ? null
        : _withRuntimeProxyState(currentDisplay, _proxySummariesByTagCache);
    _publishProxyRuntimeVisualStates();
    _publishTrafficDashboardSnapshot();
    _scheduleVpnNotificationSync();
  }

  AppProxySummary? _displayProxyForSelectedTag(String tag) {
    final normalizedTag = tag.trim();
    if (normalizedTag.isEmpty) {
      return null;
    }
    final currentDisplay = _displayProxyCache;
    if (currentDisplay != null && currentDisplay.tag == normalizedTag) {
      return currentDisplay;
    }
    for (final proxy in _activeProxiesCache) {
      if (proxy.tag == normalizedTag) {
        return proxy;
      }
    }

    _ensureActiveLookupCaches();
    if (isLowestProxyTag(normalizedTag)) {
      if (_activeOutboundByTagLookup.isEmpty) {
        return null;
      }
      final selectedOutbound = _lowestSelectedOutbound(
        normalizedTag,
        _activeVisibleOutboundsLookup,
      );
      if (selectedOutbound == null) {
        final members = _concreteTagsForProxyGroup(normalizedTag);
        final allUnavailable =
            members.isNotEmpty &&
            members.every(_unavailableLatencyTags.contains);
        return fastestProxySummary(
          null,
          highlighted: true,
          checking: _urlTestInFlight,
          unavailable: allUnavailable,
        );
      }
      final selectedGroup = _subscriptionGroupForTag(
        _runtimeLowestOutboundTagFor(normalizedTag) ?? '',
      );
      final selectedSummary = selectedGroup == null
          ? _displaySummaryForOutbound(selectedOutbound)
          : _displaySummaryForGroup(selectedGroup);
      return fastestProxySummary(selectedSummary, highlighted: true);
    }

    final group = _activeGroupByTagLookup[normalizedTag];
    if (group != null) {
      return _displaySummaryForGroup(group);
    }
    final chain = _proxyChainForTag(normalizedTag);
    if (chain != null) {
      return _displaySummaryForProxyChain(chain);
    }
    final outbound = _activeOutboundByTagLookup[normalizedTag];
    if (outbound != null) {
      return _displaySummaryForOutbound(outbound);
    }
    return null;
  }

  AppProxySummary? _displaySummaryForProxyChain(SubscriptionProxyChain chain) {
    final tag = chain.tag.trim();
    final target = _targetOutboundForProxyChain(chain);
    if (tag.isEmpty || target == null) {
      return null;
    }
    final targetSummary = _displaySummaryForOutbound(target);
    final detourName = _proxyDisplayNameForTag(chain.detourTag);
    final latencyInvalidated = _proxyRuntime.isLatencyInvalidated(tag);
    final runtimeLatency = _runtimeLatencies[tag];
    final latencyUnavailable =
        !latencyInvalidated && _unavailableLatencyTags.contains(tag);
    final latencyError = latencyInvalidated ? null : _latencyErrors[tag];
    final targetCountry = outboundDisplayCountryCode(
      target,
      markAllServersRussia: false,
    );
    return targetSummary.copyWith(
      tag: tag,
      displayName: chain.name.trim().isEmpty
          ? '$detourName -> ${targetSummary.displayName}'
          : chain.name.trim(),
      detailText: 'Chain · $detourName -> ${targetSummary.displayName}',
      protocolLabel: 'Chain · ${targetSummary.protocolLabel}',
      countryCode: targetCountry.isNotEmpty
          ? targetCountry
          : _normalizeCountryCode(chain.targetCountry),
      latency: runtimeLatency ?? targetSummary.latency,
      clearLatency:
          runtimeLatency == null &&
          targetSummary.latency == null &&
          latencyUnavailable,
      latencyFresh:
          !latencyInvalidated &&
          (runtimeLatency != null || targetSummary.latencyFresh),
      latencyChecking: _latencyCoordinator.isChecking(tag),
      latencyUnavailable: latencyUnavailable,
      latencyError: latencyError,
      clearLatencyError: latencyError == null,
      highlighted: _selectedProxyTag == tag,
    );
  }

  AppProxySummary _displaySummaryForOutbound(Outbound outbound) {
    final protocolLabel = outboundProtocolLabel(outbound);
    final endpointLabel = _endpointLabel(outbound);
    final latencyInvalidated = _proxyRuntime.isLatencyInvalidated(outbound.tag);
    final runtimeLatency = _runtimeLatencies[outbound.tag];
    final latencyUnavailable =
        !latencyInvalidated && _unavailableLatencyTags.contains(outbound.tag);
    return AppProxySummary(
      tag: outbound.tag,
      displayName: outbound.name.trim().isEmpty ? outbound.tag : outbound.name,
      countryCode: _displayOutboundCountry(outbound),
      type: outbound.type,
      server: outbound.server,
      port: outbound.port,
      detailText: '$protocolLabel · $endpointLabel',
      ip: outbound.info.externalIp?.trim() ?? '',
      latency: _proxyRuntime.isLatencyCleared(outbound.tag)
          ? null
          : runtimeLatency ?? outbound.info.latestPing,
      latencyFresh: !latencyInvalidated && runtimeLatency != null,
      latencyChecking: _latencyCheckingForTag(outbound.tag),
      latencyUnavailable: latencyUnavailable,
      latencyError: latencyInvalidated ? null : _latencyErrors[outbound.tag],
      protocolLabel: protocolLabel,
      endpointLabel: endpointLabel,
      highlighted: _selectedProxyTag == outbound.tag,
    );
  }

  AppProxySummary _displaySummaryForGroup(SubscriptionGroup group) {
    final selectedChild = _selectedGroupOutbound(group);
    final selectedSummary = selectedChild == null
        ? null
        : _displaySummaryForOutbound(selectedChild);
    final members = _concreteTagsForProxyGroup(group.tag);
    final childCount = members.length;
    final protocolLabel = selectedSummary == null
        ? _unselectedGroupProtocolLabels.putIfAbsent(
            group.tag,
            () => unselectedGroupProtocolLabel(
              group.tag,
              _activeGroupByTagLookup,
              _activeOutboundByTagLookup,
            ),
          )
        : 'URLTest · ${selectedSummary.protocolLabel}';
    final groupDelay = !_connected
        ? summarizeMeasuredGroupLatency(
            members,
            (tag) => _runtimeLatencies[tag],
            _urlTestProgressResultForTag,
          )
        : null;
    return AppProxySummary(
      tag: group.tag,
      displayName: group.name.trim().isEmpty ? group.tag : group.name,
      countryCode: groupDisplayCountryCode(
        fallbackCountryCode:
            _groupCountryCodesCache[group.tag] ?? group.country,
        selectedCountryCode: selectedSummary?.countryCode,
        markAllServersRussia: _markAllServersRussia,
      ),
      type: 'urltest',
      server: '',
      port: 0,
      detailText: protocolLabel,
      ip: selectedSummary?.ip ?? '',
      latency: groupDelay?.delay ?? selectedSummary?.latency,
      latencyFresh: groupDelay != null
          ? groupDelay.delay != null
          : selectedSummary?.latencyFresh ?? false,
      latencyChecking:
          (selectedSummary?.latencyChecking ?? false) ||
          members.any(_latencyCheckingForTag),
      latencyUnavailable:
          groupDelay?.unavailable ??
          selectedSummary?.latencyUnavailable ??
          false,
      latencyError: selectedSummary?.latencyError,
      protocolLabel: protocolLabel,
      endpointLabel: selectedSummary?.endpointLabel ?? '',
      isGroup: true,
      membersSelectable: true,
      childCount: childCount,
      selectedChildTag: selectedChild?.tag,
      selectedChildName: selectedSummary?.displayName,
      highlighted: true,
    );
  }

  AppProxySummary _withRuntimeProxyState(
    AppProxySummary proxy,
    Map<String, AppProxySummary> summariesByTag,
  ) {
    if (isLowestProxyTag(proxy.tag)) {
      final selectedTag = _runtimeLowestOutboundTagFor(proxy.tag);
      final selectedGroupTag =
          selectedTag != null &&
              _activeGroupByTagLookup.containsKey(selectedTag)
          ? selectedTag
          : null;
      final selectedLeafTag = selectedGroupTag == null
          ? selectedTag
          : resolveRuntimeGroupLeaf(
              _activeGroupByTagLookup,
              selectedGroupTag,
              _runtimeGroupSelections,
            );
      final selected =
          selectedLeafTag == null ||
              _unavailableLatencyTags.contains(selectedLeafTag) ||
              _latencyErrors.containsKey(selectedLeafTag)
          ? null
          : selectedGroupTag != null
          ? _displaySummaryForGroup(_activeGroupByTagLookup[selectedGroupTag]!)
          : summariesByTag[selectedLeafTag] ??
                _displayProxyForSelectedTag(selectedLeafTag);
      if (selected == null) {
        final checking =
            _checkingAllServers || _latencyCoordinator.isChecking(proxy.tag);
        final members = checking
            ? const <String>[]
            : _concreteTagsForProxyGroup(proxy.tag);
        final offline = !_connected && !checking
            ? summarizeMeasuredGroupLatency(
                members,
                (tag) => _runtimeLatencies[tag],
                _urlTestProgressResultForTag,
              )
            : null;
        return proxy.copyWith(
          displayName: lowestProxyBaseLabel(proxy.tag),
          countryCode: '',
          type: 'urltest',
          detailText: 'URLTest · auto',
          ip: '',
          ipChecking: false,
          latency: offline?.delay,
          clearLatency: offline?.delay == null,
          latencyFresh: offline?.delay != null,
          latencyChecking: checking,
          latencyUnavailable:
              offline?.unavailable ??
              (members.isNotEmpty &&
                  members.every(_unavailableLatencyTags.contains)),
          clearLatencyError: true,
          protocolLabel: 'URLTest · auto',
          endpointLabel: '',
          clearSelectedChildTag: true,
          clearSelectedChildName: true,
          highlighted: proxy.tag == _selectedProxyTag,
        );
      }
      final selectedWithRuntime = selected.isGroup
          ? selected
          : _withDirectRuntimeProxyState(selected);
      return fastestProxySummary(
        selectedWithRuntime,
        highlighted: proxy.tag == _selectedProxyTag,
      );
    }

    if (proxy.isGroup) {
      final managedGroup = _activeGroupByTagLookup[proxy.tag];
      if (managedGroup != null) {
        return _displaySummaryForGroup(managedGroup).copyWith(
          childTags: proxy.childTags,
          highlighted:
              _selectedProxyTag == proxy.tag ||
              _activeRuntimeLowestOutboundTag() == proxy.tag,
        );
      }
      final fullChildTags = _fullChildTagsForProxy(proxy);
      final runtimeSelected = _runtimeGroupSelections[proxy.tag];
      final selectedChildTag =
          runtimeSelected != null && fullChildTags.contains(runtimeSelected)
          ? runtimeSelected
          : proxy.selectedChildTag;
      final selectedChild = selectedChildTag == null
          ? null
          : summariesByTag[selectedChildTag];
      final selectedChildWithRuntime = selectedChild == null
          ? null
          : _withDirectRuntimeProxyState(selectedChild);
      final selectedCountry =
          selectedChildWithRuntime?.countryCode.trim() ?? '';
      final selectedChildName =
          selectedChildWithRuntime?.displayName ?? proxy.selectedChildName;
      final selectedProtocol = selectedChildWithRuntime?.protocolLabel;
      final hasSelectedChild =
          selectedChildName != null && selectedChildName.isNotEmpty;
      final childCount = proxy.childCount > 0
          ? proxy.childCount
          : proxy.childTags.length;
      final childSelectedByUser = _tagsContain(
        fullChildTags,
        _selectedProxyTag,
      );
      final childSelectedByLowest = _tagsContain(
        fullChildTags,
        _activeRuntimeLowestOutboundTag(),
      );
      final selectedByLowest =
          isLowestProxyTag(_selectedProxyTag) &&
          _activeRuntimeLowestOutboundTag() == proxy.tag;
      final unavailable =
          selectedChildWithRuntime?.latencyUnavailable ??
          proxy.latencyUnavailable;
      return proxy.copyWith(
        countryCode: selectedCountry.isNotEmpty
            ? selectedCountry
            : proxy.countryCode,
        detailText: hasSelectedChild
            ? 'URLTest · $selectedChildName'
            : 'URLTest · $childCount outbounds',
        ip: selectedChildWithRuntime?.ip ?? proxy.ip,
        ipChecking: selectedChildWithRuntime?.ipChecking ?? false,
        latency: selectedChildWithRuntime?.latency,
        clearLatency: selectedChildWithRuntime?.latency == null,
        latencyFresh: selectedChildWithRuntime?.latencyFresh ?? false,
        latencyChecking:
            selectedChildWithRuntime?.latencyChecking ??
            (selectedChildTag != null
                ? _latencyCheckingForTag(selectedChildTag)
                : fullChildTags.any(_latencyCheckingForTag)),
        latencyUnavailable: unavailable,
        latencyError: selectedChildWithRuntime?.latencyError,
        clearLatencyError: selectedChildWithRuntime?.latencyError == null,
        protocolLabel: selectedProtocol == null || selectedProtocol.isEmpty
            ? proxy.protocolLabel
            : 'URLTest · $selectedProtocol',
        endpointLabel:
            selectedChildWithRuntime?.endpointLabel ?? proxy.endpointLabel,
        selectedChildTag: selectedChildTag,
        clearSelectedChildTag: selectedChildTag == null,
        selectedChildName: selectedChildName,
        clearSelectedChildName: selectedChildName == null,
        highlighted:
            _selectedProxyTag == proxy.tag ||
            childSelectedByUser ||
            selectedByLowest ||
            (isLowestProxyTag(_selectedProxyTag) && childSelectedByLowest),
      );
    }

    return _withDirectRuntimeProxyState(proxy);
  }

  AppProxySummary _withDirectRuntimeProxyState(AppProxySummary proxy) {
    final currentOutbound = _activeOutboundByTagLookup[proxy.tag];
    final latencyChecking = _latencyCheckingForTag(proxy.tag);
    final latencyInvalidated = _proxyRuntime.isLatencyInvalidated(proxy.tag);
    final runtimeLatency = _runtimeLatencies[proxy.tag];
    final latencyUnavailable =
        ProxyRuntimeController.effectiveLatencyUnavailable(
          urlTestUnavailable:
              !latencyInvalidated &&
              _unavailableLatencyTags.contains(proxy.tag),
          endpointFallbackReachable: false,
        );
    final latencyError = ProxyRuntimeController.effectiveLatencyError(
      urlTestError: latencyInvalidated ? null : _latencyErrors[proxy.tag],
      endpointFallbackReachable: false,
    );
    final parentGroupTag = proxy.parentGroupTag;
    final highlightedByGroupUrlTest =
        parentGroupTag != null &&
        resolveRuntimeGroupLeaf(
              _activeGroupByTagLookup,
              parentGroupTag,
              _runtimeGroupSelections,
            ) ==
            proxy.tag;
    final highlightedByLowest =
        isLowestProxyTag(_selectedProxyTag) &&
        _activeRuntimeLowestOutboundTag() == proxy.tag;
    final shouldClearLatency =
        runtimeLatency == null &&
        (latencyUnavailable || _proxyRuntime.isLatencyCleared(proxy.tag));
    final activeIpMatches =
        _connected && _activeProxyIp.outboundTag == proxy.tag;
    final activeIpOverride = activeIpMatches && _activeProxyIp.hasKnownIp
        ? _activeProxyIp.ip
        : null;
    final activeIpChecking =
        activeIpMatches && _activeProxyIp.state == ActiveProxyIpState.checking;
    return proxy.copyWith(
      countryCode: currentOutbound == null
          ? null
          : _displayOutboundCountry(currentOutbound),
      ip: activeIpOverride ?? currentOutbound?.info.externalIp?.trim(),
      ipChecking: activeIpChecking,
      latency: runtimeLatency,
      clearLatency: shouldClearLatency,
      latencyFresh:
          !latencyInvalidated && runtimeLatency != null && latencyError == null,
      latencyChecking: latencyChecking,
      latencyUnavailable: latencyUnavailable,
      latencyError: latencyError,
      clearLatencyError: latencyError == null,
      highlighted:
          highlightedByGroupUrlTest ||
          highlightedByLowest ||
          _selectedProxyTag == proxy.tag,
    );
  }

  List<String> _fullChildTagsForProxy(AppProxySummary proxy) {
    _ensureActiveLookupCaches();
    final group = _activeGroupByTagLookup[proxy.tag];
    return group?.outboundTags ?? proxy.childTags;
  }

  bool _tagsContain(List<String> tags, String? tag) {
    final normalized = tag?.trim() ?? '';
    if (normalized.isEmpty) {
      return false;
    }
    return tags.contains(normalized);
  }

  bool _proxyCacheContainsTag(String? tag) {
    final normalized = tag?.trim() ?? '';
    if (normalized.isEmpty) {
      return false;
    }
    if (_displayProxyCache?.tag == normalized) {
      return true;
    }
    if (!_fullProxyListCacheReady) {
      _ensureActiveLookupCaches();
      return _activeOutboundByTagLookup.containsKey(normalized) ||
          _activeGroupByTagLookup.containsKey(normalized) ||
          _proxyChainForTag(normalized) != null ||
          isLowestProxyTag(normalized);
    }
    return _proxySummariesByTagCache.containsKey(normalized);
  }

  bool _visibleGroupProxyCacheMissingChild(String groupTag, String childTag) {
    final normalizedGroupTag = groupTag.trim();
    final normalizedChildTag = childTag.trim();
    if (normalizedGroupTag.isEmpty || normalizedChildTag.isEmpty) {
      return false;
    }
    if (!_fullProxyListCacheReady) {
      return false;
    }
    for (final proxy in _activeProxiesCache) {
      if (!proxy.isGroup || proxy.tag != normalizedGroupTag) {
        continue;
      }
      final cachedChildren = _activeGroupChildrenByTagCache[normalizedGroupTag];
      if (cachedChildren == null) {
        return !proxy.childTags.contains(normalizedChildTag);
      }
      return !cachedChildren.any((child) => child.tag == normalizedChildTag);
    }
    return false;
  }

  void _ensureActiveLookupCaches() {
    final subscription = _activeSubscription;
    final previous = _activeLookupSubscription;
    if (identical(subscription, previous)) {
      return;
    }
    _activeLookupSubscription = subscription;
    _activeOutboundByTagLookup = _activeOutboundByTagLookup.forSnapshot(
      subscription,
    );
    if (subscription == null) {
      _unselectedGroupProtocolLabels.clear();
      _activeGroupByTagLookup = const {};
      _tileGroupLabels = const {};
      return;
    }
    if (subscriptionPingSnapshotsHaveSameStructure(previous, subscription) ||
        previous != null &&
            identical(previous.outbounds, subscription.outbounds) &&
            identical(previous.groups, subscription.groups)) {
      return;
    }
    _unselectedGroupProtocolLabels.clear();
    _tileGroupLabels = proxyTileGroupLabels(subscription.groups);
    _activeGroupByTagLookup = {
      for (final group in subscription.groups) group.tag: group,
    };
  }

  bool _isGroupOnlyOutbound(Outbound outbound) {
    return outbound.config['_group_only'] == true;
  }

  bool get _resolvingLowestProxy {
    if (!_connected || !isLowestProxyTag(_selectedProxyTag)) {
      return false;
    }
    final target = _currentResolvedActiveOutboundTag();
    if (target != null && _urlTestProgressResultForTag(target) == true) {
      return false;
    }
    return _urlTestInFlight || _displayProxy?.latencyChecking == true;
  }

  String? _countryFlagEmoji(String? countryCode) {
    final normalizedCode = countryCode?.trim().toUpperCase() ?? '';
    if (!_quickTileCountryCodePattern.hasMatch(normalizedCode)) {
      return null;
    }
    final resolvedCode = switch (normalizedCode) {
      'UK' => 'GB',
      _ => normalizedCode,
    };
    final codeUnits = resolvedCode.codeUnits
        .map((unit) => 0x1F1A5 + unit)
        .toList(growable: false);
    return String.fromCharCodes(codeUnits);
  }

  String? _buildQuickSettingsTileLabel() {
    if (Platform.isAndroid &&
        _connected &&
        (_proxySelection.hasPendingRuntimeSelection ||
            _proxySelection.runtimeSelectionUnconfirmed)) {
      return _buildVpnNotificationTitle();
    }
    _ensureActiveLookupCaches();
    if (isLowestProxyTag(_selectedProxyTag)) {
      return _currentLocalizations?.coreSettingsAuto ?? 'Auto';
    }
    final groupName = _tileGroupLabels[_selectedProxyTag];
    if (groupName != null) return groupName;
    final proxyName = _displayProxy?.displayName.trim();
    if (proxyName != null && proxyName.isNotEmpty) {
      final flag = _countryFlagEmoji(_displayProxy?.countryCode);
      return flag == null ? proxyName : '$flag $proxyName';
    }
    final profileName = _activeProfile?.name.trim();
    if (profileName != null && profileName.isNotEmpty) {
      return profileName;
    }
    return null;
  }

  Future<void> _syncQuickSettingsTileLabel() async {
    final nextLabel = _buildQuickSettingsTileLabel();
    if (_lastQuickSettingsTileLabel == nextLabel) {
      return;
    }
    _lastQuickSettingsTileLabel = nextLabel;
    await _singboxRuntime.setQuickSettingsTileLabel(nextLabel);
  }

  String _buildVpnNotificationTitle() {
    final context = _navigatorKey.currentContext;
    if (_connected && context != null) {
      final l10n = AppLocalizations.of(context);
      if (_proxySelection.hasPendingRuntimeSelection) {
        return l10n.proxySwitching;
      }
      if (_proxySelection.runtimeSelectionUnconfirmed) {
        return l10n.proxySelectionUnconfirmed;
      }
    }
    final proxy = _displayProxy;
    if (proxy != null && isLowestProxyTag(proxy.tag)) {
      final auto = _currentLocalizations?.proxyLowestName ?? 'Auto';
      final child = proxy.selectedChildName?.trim() ?? '';
      return child.isEmpty ? auto : '$auto · $child';
    }
    final name = proxy?.displayName.trim();
    if (name != null && name.isNotEmpty) {
      final flag = _countryFlagEmoji(proxy?.countryCode);
      return flag == null ? name : '$flag $name';
    }
    final profileName = _activeProfile?.name.trim();
    return profileName == null || profileName.isEmpty ? 'Etonify' : profileName;
  }

  void _scheduleVpnNotificationSync() {
    if (!Platform.isAndroid) {
      return;
    }
    if (_vpnNotificationSyncTimer?.isActive ?? false) {
      return;
    }
    _vpnNotificationSyncTimer = Timer(const Duration(milliseconds: 80), () {
      _vpnNotificationSyncTimer = null;
      unawaited(_syncVpnNotificationPresentation());
    });
  }

  bool _vpnNotificationSyncInFlight = false;
  bool _vpnNotificationSyncQueued = false;

  Future<void> _syncVpnNotificationPresentation() async {
    if (_vpnNotificationSyncInFlight) {
      _vpnNotificationSyncQueued = true;
      return;
    }
    _vpnNotificationSyncInFlight = true;
    try {
      do {
        _vpnNotificationSyncQueued = false;
        await _sendVpnNotificationPresentation();
      } while (_vpnNotificationSyncQueued && mounted);
    } finally {
      _vpnNotificationSyncInFlight = false;
    }
  }

  Future<void> _sendVpnNotificationPresentation() async {
    if (!mounted || !_ready || !Platform.isAndroid) {
      return;
    }
    final context = _navigatorKey.currentContext;
    if (context == null) {
      return;
    }
    final l10n = AppLocalizations.of(context);
    final proxy = _displayProxy;
    final latency = proxy != null
        ? vpnNotificationLatencyMillis(
            proxy,
            _proxyRuntimeVisualStates.valueFor(proxy.tag),
          )
        : null;
    final targetTag = _connected
        ? (_currentResolvedActiveOutboundTag()?.trim() ?? '')
        : '';
    final title = _buildVpnNotificationTitle();
    final timeoutMillis = _urlTestTimeoutSeconds * 1000;
    final signature = <Object?>[
      _statusNotificationEnabled,
      _notificationTrafficDisplayMode.name,
      _notificationTrafficRefreshSeconds,
      title,
      latency,
      targetTag,
      _urlTestUrl,
      timeoutMillis,
      _connected,
      _locale?.languageCode ?? 'system',
      l10n.notificationTrafficTotalLabel,
    ].join('|');
    if (signature == _lastVpnNotificationPresentationSignature) {
      return;
    }
    try {
      await _singboxRuntime.updateVpnNotificationPresentation(
        detailed: _statusNotificationEnabled,
        trafficDisplayMode: _notificationTrafficDisplayMode.name,
        trafficRefreshSeconds: _notificationTrafficRefreshSeconds,
        title: title,
        latencyMillis: latency,
        groupTag: 'select',
        targetOutboundTag: targetTag,
        priorityOutboundTag: targetTag,
        excludeOutboundTag: '',
        url: _urlTestUrl,
        timeoutMillis: timeoutMillis,
        concurrency: 1,
        deadlineMillis: timeoutMillis + 5000,
        connectedText: l10n.notificationConnected,
        checkingText: l10n.notificationPingChecking,
        unavailableText: l10n.notificationPingUnavailable,
        totalLabel: l10n.notificationTrafficTotalLabel,
        refreshLabel: l10n.notificationRefreshPingAction,
        stopLabel: l10n.notificationStopAction,
      );
      _lastVpnNotificationPresentationSignature = signature;
    } catch (error) {
      // A notification must never affect the VPN lifecycle. The Android
      // foreground service still supplies its minimal required notification.
      AppLogStore.warning('notification', 'failed to sync VPN status: $error');
    }
  }

  Future<void> _requestNotificationPermissionIfNeeded({
    bool force = false,
  }) async {
    if (!Platform.isAndroid ||
        !_statusNotificationEnabled ||
        !_connected ||
        _notificationPermissionRequestInFlight ||
        (_notificationPermissionPromptAttempted && !force)) {
      return;
    }
    _notificationPermissionPromptAttempted = true;
    _notificationPermissionRequestInFlight = true;
    try {
      await _singboxRuntime.ensureNotificationPermission();
    } catch (error) {
      AppLogStore.warning('notification', 'permission request failed: $error');
    } finally {
      _notificationPermissionRequestInFlight = false;
    }
  }

  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid) {
      SubscriptionBackgroundUpdates.listen();
      SubscriptionBackgroundUpdates.onDownloadReady = () {
        if (mounted && _ready) unawaited(_syncBackgroundSubscriptionUpdates());
      };
    }
    _stateSaveQueue = AsyncWriteQueue<AppSettingsState>((state) async {
      final store = _store;
      if (store != null) {
        await store.saveState(state);
      }
    });
    ref.read(appSettingsProvider);
    _singboxRuntime = ref.read(singboxRuntimeProvider);
    _runtimeLifecycle = RuntimeLifecycleController(
      runtime: SingboxRuntimeLifecycleRuntime(_singboxRuntime),
    );
    _appUpdateService = ref.read(appUpdateServiceProvider);
    _russiaRouteDataService = ref.read(russiaRouteDataServiceProvider);
    _vpnLifecycleCommands = ref.read(vpnLifecycleCommandsProvider);
    _appSettingsCommands = ref.read(appSettingsCommandsProvider);
    _appSettingsCommands.bindRoutingHandlers(
      setBlockLeaks: _setBlockLeaks,
      setAdBlockEnabled: _setAdBlockEnabled,
      downloadAdBlockRuleSet: _downloadAdBlockRuleSet,
      deleteAdBlockRuleSet: _deleteAdBlockRuleSet,
      refreshRoutingRuleData: _installRussiaRouteData,
      setTrafficRulePreset: _setTrafficRulePreset,
      setTrafficRuleOverrides: _setTrafficRuleOverrides,
      inspectTrafficRoute: _inspectTrafficRoute,
      prepareTrafficRuleData: _prepareTrafficRuleData,
      setBypassLocalNetwork: _setBypassLocalNetwork,
      setSplitRoutingMode: _setSplitRoutingMode,
      setSplitRoutingPackages: _setSplitRoutingPackages,
      applySplitRoutingSettings: _applySplitRoutingSettings,
      preloadInstalledApps: _warmInstalledApps,
    );
    _appSettingsCommands.bindDnsHandlers(
      setDnsDirectPreset: _setDnsDirectPreset,
      setDnsDirectResolver: _setDnsDirectResolver,
      setDnsProxyPreset: _setDnsProxyPreset,
      setDnsProxyResolver: _setDnsProxyResolver,
      setDnsSecureOnly: _setDnsSecureOnly,
      setDnsDirectThroughProxy: _setDnsDirectThroughProxy,
    );
    _appSettingsCommands.bindExperimentalHandlers(
      setExperimentalTcpFastOpen: _setExperimentalTcpFastOpen,
      setExperimentalTcpMultiPath: _setExperimentalTcpMultiPath,
      setExperimentalInterruptExistingConnections:
          _setExperimentalInterruptExistingConnections,
      setExperimentalUrlTestStrictTolerance:
          _setExperimentalUrlTestStrictTolerance,
      setExperimentalFakeIpEnabled: _setExperimentalFakeIpEnabled,
      setTlsFragmentationMode: _setTlsFragmentationMode,
      setMemoryLimitEnabled: _setMemoryLimitEnabled,
    );
    _appSettingsCommands.bindSecurityHandlers(
      setAllowUntrustedProxyCertificates: _setAllowUntrustedProxyCertificates,
      setAllowUntrustedSubscriptionCertificates:
          _setAllowUntrustedSubscriptionCertificates,
    );
    _appSettingsCommands.bindLogsHandlers(
      setSingBoxLogLevel: _setSingBoxLogLevel,
    );
    _proxyRuntimeVisualStates = ref.read(proxyRuntimeVisualStoreProvider);
    _subscriptionCoordinator = SubscriptionCoordinator(
      runtime: ref.read(subscriptionRuntimeControllerProvider),
      refreshSubscription: (id) => SubscriptionStore.refresh(
        id,
        onlyDueSources: true,
        allowInsecureTls: _allowUntrustedSubscriptionCertificates,
      ),
    );
    _bootstrapController = ref.read(
      appBootstrapControllerProvider(_fallbackClientVersionLabel),
    );
    _runtimeCommands = RuntimeCommandCoordinator(
      selectOutbound: (groupTag, outboundTag) => _singboxRuntime.selectOutbound(
        groupTag: groupTag,
        outboundTag: outboundTag,
      ),
    );
    _latencyCoordinator = LatencyCoordinator(
      runTest: (request) => _singboxRuntime.urlTest(
        groupTag: request.groupTag,
        targetOutboundTag: request.targetOutboundTag,
        priorityOutboundTag: request.priorityOutboundTag,
        excludeOutboundTag: request.excludeOutboundTag,
        url: request.url,
        timeoutMillis: request.timeoutMillis,
        concurrency: request.concurrency,
        deadlineMillis: request.deadlineMillis,
        force: request.force,
        mode: request.mode,
        includeOutboundTags: request.includeOutboundTags,
        logicalSessionId: request.logicalSessionId,
        physicalNetworkEpoch: request.physicalNetworkEpoch,
        startupLeaseToken: request.startupLeaseToken,
      ),
      cancelTest: (groupTag, targetOutboundTag) =>
          _singboxRuntime.cancelUrlTest(
            groupTag: groupTag,
            targetOutboundTag: targetOutboundTag,
          ),
      isConnected: () => _connected || _offlineProbeRunning,
      isForeground: () => _foregroundLifecycleActive,
      activeOutboundTag: () => _currentResolvedActiveOutboundTag() ?? '',
      testUrl: () => _urlTestUrl,
      outboundCount: () {
        _ensureActiveLookupCaches();
        return latencySessionOutboundCount(
          visibleOutboundCount: _activeVisibleOutboundsLookup.length,
          runtimeOutboundTags: _runtimeRecovery.lastStartedUrlTestOutboundTags,
        );
      },
      timeoutSeconds: () => _urlTestTimeoutSeconds,
      concurrency: () => _urlTestConcurrency,
      canRunDiagnostics: () =>
          (_offlineProbeRunning && _runtimeOperations.urlTestReady) ||
          (_connected && _runtimeOperations.urlTestReady),
      operationGeneration: () => _runtimeOperations.urlTestGeneration,
      eventBaselineTimes: () => _proxyRuntime.runtimeLatencyTimes,
      expectedTags: () => _expectedLatencyTagsForSession(''),
      excludedTags: () => _userExcludedTags,
      onTargetCheckChanged: (tag) {
        final pending = _pendingTargetVisualTags;
        final schedule = pending.isEmpty;
        pending.add(tag);
        if (schedule) {
          scheduleMicrotask(() {
            final tags = pending.toList(growable: false);
            pending.clear();
            if (mounted) _publishProxyRuntimeVisualStatesForUrlTestTags(tags);
          });
        }
      },
      onSessionChanged: (running, kind, targetTag) {
        if (running && kind == LatencySessionKind.full) {
          _partialGroupUrlTestInProgress = _latencyCoordinator.isPartialSession;
          _partialUrlTestTags = _partialGroupUrlTestInProgress
              ? _latencyCoordinator.sessionExpectedTags
              : const {};
        }
        final fullSessionRunning = running && kind == LatencySessionKind.full;
        final startingFullSession =
            fullSessionRunning && !_fullUrlTestSessionRunning;
        if (startingFullSession) {
          _periodicUrlTestDeadline.clear();
        } else if (!running &&
            kind == LatencySessionKind.full &&
            _autoCheckServers &&
            _connected) {
          _periodicUrlTestDeadline.reset(
            now: DateTime.now(),
            interval: Duration(seconds: max(15, _urlTestIntervalSeconds)),
          );
        }
        if (!running || startingFullSession) {
          _pendingUrlTestResults.clear();
        }
        if (!running) {
          _flushPendingLatestPings();
        }
        _fullUrlTestSessionRunning = fullSessionRunning;
        _urlTestInFlightNotifier.value =
            running && (kind == null || kind == LatencySessionKind.full);
        ref
            .read(proxyLatencySessionProvider.notifier)
            .update(running: running, kind: kind, targetTag: targetTag);
        if (running) {
          _urlTestCancelled = false;
        }
        _updateUrlTestProgress(
          isRunning: fullSessionRunning,
          resetCounter: startingFullSession && !_partialGroupUrlTestInProgress,
          publishVisualRevision:
              kind != LatencySessionKind.targeted &&
              _partialUrlTestTags.isEmpty,
        );
        if (_offlineUrlTestSession != null) {
          _publishOfflineUrlTestProgress();
        }
        if (!mounted) return;
        if (kind == LatencySessionKind.targeted && targetTag.isNotEmpty) {
          // The home ping and affected group rows listen to their own state.
          // Starting/stopping one probe must not map every proxy or rebuild
          // the connection control and the rest of the application shell.
          _publishProxyRuntimeVisualStatesForUrlTestTags([targetTag]);
        } else if (_partialUrlTestTags.isNotEmpty) {
          _publishProxyRuntimeVisualStatesForUrlTestTags(_partialUrlTestTags);
          if (!running) _partialUrlTestTags = const {};
        } else {
          setState(_applyRuntimeStateToDerivedCaches);
        }
        unawaited(_syncQuickSettingsTileLabel());
        if (!running) {
          // Session completion must finish before an overdue refresh can apply.
          scheduleMicrotask(() {
            if (mounted) _startSubscriptionAutoRefresh();
          });
        }
        if (!running &&
            _autoCheckServers &&
            _connected &&
            _foregroundLifecycleActive &&
            !_runtimeIntent.explicitStopInProgress &&
            !_runtimeTransitionInProgress &&
            !_groupUrlTestScheduler.hasPendingWork) {
          _schedulePeriodicGroupUrlTest();
        }
      },
    );
    _configCoordinator = SingboxConfigCoordinator(
      readSnapshot: _currentSingboxConfigSnapshot,
      isMounted: () => mounted,
      ensureActiveSubscriptionHydrated:
          _ensureActiveSubscriptionHydratedForRuntime,
      ensureConfigDataReady: () async {
        await Future.wait([
          if (_adBlockEnabled) _ensureAdBlockStatusLoaded(),
          if (_useRussiaRouteData && _russiaRouteDataStatus.needsBundledInstall)
            _ensureBundledRussiaRules(),
        ]);
      },
      runtimeLifecycle: _runtimeLifecycle,
      applyStartupValidationResult: _applyStartupValidationResult,
      showNoValidOutboundsWarning: _showNoValidOutboundsWarning,
      setPhase: _setConfigCoordinatorPhase,
      showRuntimeFailure: _showRuntimeConfigFailure,
      logCall: _logLibboxCall,
      trimRuntimeStartMemory: _trimRuntimeStartMemory,
      onRuntimeLifecycleTimeout: _handleRuntimeLifecycleTimeout,
      cacheStartedBuild: _cacheLastStartedBuild,
      syncRuntimeState: _syncRuntimeState,
      readRuntimeStatus: _singboxRuntime.status,
      readConfigPath: _singboxRuntime.getConfigPath,
      refreshCapabilities: _refreshCoreCapabilities,
      allowRuntimeApply: () => !_splitRoutingResetSession.pending,
    );
    _appTrafficMonitor = AppTrafficMonitor(
      host: AppTrafficMonitorHost(
        isMounted: () => mounted,
        isForegroundLifecycleActive: () => _foregroundLifecycleActive,
        isConnected: () => _connected,
        isConnecting: () => _connectionBusy,
        isHideServerIp: () => _hideServerIp,
        getConnectedSince: () => _connectedSince,
        getActiveProfile: () => _activeProfile,
        getActiveProxy: () => _displayProxy,
      ),
    );
    _runtimeEvents = RuntimeEventController(
      events: _singboxRuntime.events,
      onState: _handleRuntimeStateEvent,
      onStatus: _appTrafficMonitor.handleTrafficStatusEvent,
      onNetwork: _handleRuntimeNetworkEvent,
      onGroups: _applyGroupUpdates,
      onUrlTest: _handleRuntimeUrlTestEvent,
      shouldRecordLog: _shouldRecordSingBoxLog,
      onRuntimeLogIssue: _handleRuntimeLogIssue,
    );
    _proxyLocationCoordinator = ProxyLocationCoordinator(
      runtime: _singboxRuntime,
      getLocationLookupLimit: () => _locationLookupLimit,
      getLocationLookupTimeoutSeconds: () => _locationLookupTimeoutSeconds,
      getLocationLookupConcurrency: () => _locationLookupConcurrency,
      isConnected: () => _connected,
      isForegroundLifecycleActive: () => _foregroundLifecycleActive,
      isMarkAllServersRussia: () => _markAllServersRussia,
      isProxyPanelInteractionActive: () => _proxyPanelInteractionActive,
      getDiagnosticGeneration: () => _runtimeOperations.diagnosticGeneration,
      getActiveSubscription: () => _activeSubscription,
      getBestOutbounds: _bestOutboundsForLocationLookup,
      hasResolvedExternalLocation: _hasResolvedExternalLocation,
      getEffectiveOutboundLatency: _effectiveOutboundLatency,
      onApplyResolvedInfos: _applyResolvedExternalIpInfos,
    );
    _visibleLocationResultBatcher = ProxyLocationResultBatcher(
      onApplyResolvedInfos: _applyResolvedExternalIpInfos,
    );
    _deepLinkImportCoordinator = DeepLinkImportCoordinator(
      host: DeepLinkImportHost(
        isMounted: () => mounted,
        isReady: () => _ready,
        isOnboardingCompleted: () => _onboardingCompleted,
        isLegalAccepted: () => _legalAccepted,
        getNavigatorContext: () => _navigatorKey.currentContext,
        showSnackBar: _showAppSnackBar,
        runSubscriptionOperationWithWarning:
            _runSubscriptionOperationWithWarning,
        getSubscriptionOperationTimeout: () => _subscriptionOperationTimeout,
        getAllowUntrustedSubscriptionCertificates: () =>
            _allowUntrustedSubscriptionCertificates,
        onSubscriptionRouteAttempt: _handleSubscriptionRouteAttempt,
        reloadSubscriptions: _reloadSubscriptions,
        offerLikelyHwidFix: _offerLikelyHwidFix,
        userFacingSubscriptionError: _userFacingSubscriptionError,
        getExistingSubscriptions: () => _subscriptions,
      ),
    );
    _vpnLifecycleCommands.bind(
      toggle: (source) => _toggleConnection(source: source),
      stop: (reason, allowQueuedRestart) =>
          _stopRuntime(reason: reason, allowQueuedRestart: allowQueuedRestart),
    );
    WidgetsBinding.instance.addObserver(this);
    _configureImageCacheForAndroid();
    _refreshThemeCache();
    unawaited(_deepLinkImportCoordinator.start());
    unawaited(_bootstrap());
  }

  Future<AppVersionInfo> _readAppVersionInfo() =>
      _bootstrapController.readAppVersionInfo();

  Future<void> _refreshAppVersionInfo() async {
    final info = await _readAppVersionInfo();
    if (!mounted) return;
    final nextVersion = info.displayVersion;
    final nextBuildNumber = info.updateBuildNumber;
    if (_clientVersionLabel == nextVersion &&
        _clientVersionCode == nextBuildNumber &&
        _clientPackageName == info.packageName) {
      return;
    }
    setState(() {
      _clientVersionLabel = nextVersion;
      _clientVersionCode = nextBuildNumber;
      _clientPackageName = info.packageName;
    });
  }

  @override
  void dispose() {
    _installedAppsCacheGeneration++;
    _installedAppsWarmupFuture = null;
    SubscriptionBackgroundUpdates.onDownloadReady = null;
    _vpnLifecycleCommands.unbind();
    _appSettingsCommands.unbindRoutingHandlers();
    _appSettingsCommands.unbindDnsHandlers();
    _appSettingsCommands.unbindExperimentalHandlers();
    _appSettingsCommands.unbindSecurityHandlers();
    _appSettingsCommands.unbindLogsHandlers();
    WidgetsBinding.instance.removeObserver(this);
    _subscriptionAutoRefreshTimer?.cancel();
    _subscriptionApplyWait.dispose();
    _latencyCoordinator.dispose();
    _runtimeRecovery.dispose();
    _proxyLocationCoordinator.dispose();
    _visibleLocationResultBatcher.dispose();
    _resumeForegroundSyncTimer?.cancel();
    _groupUrlTestScheduler.dispose();
    _startupLatencyDeadline.dispose();
    _networkRecovery.dispose();
    _configCoordinator.dispose();
    _settingsConfigApplyTimer?.cancel();
    _proxyVisualRevisionDebounceTimer?.cancel();
    _runtimeLifecycle.dispose();
    _runtimeCommands.dispose();
    _activeProxyIpController.dispose();
    _proxySelection.dispose();
    _derivedCacheBuildTimer?.cancel();
    _proxyListCacheReleaseTimer?.cancel();
    _vpnNotificationSyncTimer?.cancel();
    _flushPendingLatestPings(updateCatalog: false);
    _persistLatestPingsDebounceTimer?.cancel();
    _persistLatestPingsDebounceTimer = null;
    final pendingStateSave = _saveStateDebounceTimer?.isActive ?? false;
    _saveStateDebounceTimer?.cancel();
    _saveStateDebounceTimer = null;
    final stateWrites = pendingStateSave
        ? _stateSaveQueue.add(_currentSettingsState())
        : _stateSaveQueue.idle;
    _urlTestInFlightNotifier.dispose();
    _urlTestProgressNotifier.dispose();
    _appUpdateOffer.dispose();
    unawaited(_runtimeEvents.dispose());
    _deepLinkImportCoordinator.dispose();
    final store = _store;
    if (_ownsStore && store != null) {
      unawaited(stateWrites.whenComplete(store.close));
    }
    _proxyRuntime.dispose();
    _appTrafficMonitor.dispose();
    _publicIpController.dispose();
    _serverIpMetadataController.dispose();
    _serverConnectionInfo.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_appLifecycleState == state) {
      return;
    }
    _appLifecycleState = state;
    _subscriptionApplyWait.setForeground(_foregroundLifecycleActive);
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _refreshOverdueOnEntryPending = true;
    }
    if (_foregroundLifecycleActive) {
      _resumeForegroundWork();
    } else {
      _flushPendingLatestPings();
      if (_saveStateDebounceTimer?.isActive ?? false) {
        unawaited(_persistState());
      }
      _suspendForegroundWork();
    }
  }

  @override
  void didHaveMemoryPressure() {
    super.didHaveMemoryPressure();
    _runMemoryPressureCleanup('system_memory_pressure');
  }

  void _configureImageCacheForAndroid() {
    if (!Platform.isAndroid) {
      return;
    }
    final cache = PaintingBinding.instance.imageCache;
    if (cache.maximumSizeBytes > _androidImageCacheMaximumBytes) {
      cache.maximumSizeBytes = _androidImageCacheMaximumBytes;
    }
    if (cache.maximumSize > _androidImageCacheMaximumEntries) {
      cache.maximumSize = _androidImageCacheMaximumEntries;
    }
  }

  void _runMemoryPressureCleanup(String reason) {
    final cache = PaintingBinding.instance.imageCache;
    final imageBytesBefore = cache.currentSizeBytes;
    final imageEntriesBefore = cache.currentSize;
    final proxyCacheBefore = _activeProxiesCache.length;
    final groupCacheBefore = _activeGroupChildrenByTagCache.length;
    final samplesBefore = _appTrafficMonitor.samplesCount;
    final installedAppsBefore = _installedAppsCache.length;
    final proxyChainSourcesBefore = _proxyChainTargetSourceCache.length;

    cache.clear();
    cache.clearLiveImages();
    _configureImageCacheForAndroid();
    clearInstalledAppIconCache();
    _clearInstalledAppsCache();

    _proxyChainTargetSourceCache.clear();
    final fullProxyCacheReleased =
        !_proxyPanelOpen && _releaseFullProxyListCache(reason: reason);
    _proxyRuntimeVisualStates.pruneUnobserved(
      additionalPinnedTags: [?_displayProxyCache?.tag],
    );
    _preloadedProxyFlagCodes = const <String>{};
    _appTrafficMonitor.handleMemoryPressure(connected: _connected);

    AppLogStore.info(
      'memory cleanup',
      'reason=$reason imageBytesBefore=$imageBytesBefore '
          'imageEntriesBefore=$imageEntriesBefore '
          'proxyRowsBefore=$proxyCacheBefore groupCachesBefore=$groupCacheBefore '
          'proxyChainSourcesBefore=$proxyChainSourcesBefore '
          'trafficSamplesBefore=$samplesBefore '
          'installedAppsBefore=$installedAppsBefore '
          'proxyViewModelsRetained=${!fullProxyCacheReleased}',
    );
  }

  int _proxyPanelVisibleRows() {
    final total = _activeTopLevelProxiesCount;
    if (total <= 0) {
      return _activeProfileCache == null ? 0 : 1;
    }
    return total;
  }

  void _showAppSnackBar(
    String message, {
    AppNoticeTone tone = AppNoticeTone.info,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    final context = _navigatorKey.currentContext;
    if (context == null) {
      return;
    }
    AppNotice.show(
      context,
      message,
      tone: tone,
      actionLabel: actionLabel,
      onAction: onAction,
    );
  }

  void _handleSubscriptionRouteAttempt(
    SubscriptionFetchRoute route,
    bool isFallback,
  ) {
    if (!isFallback || route != SubscriptionFetchRoute.underlying) {
      return;
    }
    _showAppSnackBar(
      _currentLocalizations?.remoteDownloadRetryWithoutVpnHint ??
          'The VPN route did not respond. Retrying without VPN.',
    );
  }

  AppLocalizations? get _currentLocalizations {
    final context = _navigatorKey.currentContext;
    return context == null
        ? null
        : Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  String get _vpnStartFailedMessage =>
      _currentLocalizations?.vpnStartFailed ?? 'Failed to start VPN.';

  String get _vpnStartTimedOutMessage =>
      _currentLocalizations?.vpnStartTimedOut ??
      'VPN did not start within 15 seconds. Startup was stopped.';

  String get _vpnStopFailedMessage =>
      _currentLocalizations?.vpnStopFailed ?? 'Failed to stop VPN.';

  Future<void> _checkForClientUpdatesIfDue() async {
    await _refreshAppVersionInfo();
    if (!mounted || (Platform.isAndroid && _clientVersionCode <= 0)) return;
    await _cleanupInstalledUpdateArtifactsIfNeeded(showSnackBar: true);
    final channel = _updateChannel;
    final result = await _appUpdateService.checkForUpdates(
      currentVersion: _clientVersionLabel,
      currentBuildNumber: _clientVersionCode,
      channel: channel,
    );
    unawaited(
      _appUpdateService.refreshChangelogAfterCheck(result, channel: channel),
    );
    if (!mounted ||
        channel != _updateChannel ||
        (result.status != AppUpdateStatus.updateAvailable &&
            result.status != AppUpdateStatus.downloaded)) {
      return;
    }
    if (Platform.isAndroid) _appUpdateOffer.value = result;
  }

  Future<void> _cleanupInstalledUpdateArtifactsIfNeeded({
    bool showSnackBar = false,
  }) async {
    if (_updateCleanupInFlight ||
        _clientVersionLabel.trim().isEmpty ||
        (Platform.isAndroid && _clientVersionCode <= 0)) {
      return;
    }
    _updateCleanupInFlight = true;
    try {
      final result = await _appUpdateService.cleanupInstalledUpdateArtifacts(
        currentVersion: _clientVersionLabel,
        currentBuildNumber: _clientVersionCode,
      );
      if (!result.changed) {
        return;
      }
      AppLogStore.info(
        'updates',
        'installed update cleanup files=${result.deletedFiles} '
            'metadataChanged=${result.metadataChanged} '
            'installedAtLeastLatest=${result.installedAtLeastLatest} '
            'current=$_clientVersionLabel+$_clientVersionCode',
      );
      if (!showSnackBar ||
          !result.installedAtLeastLatest ||
          result.deletedFiles <= 0) {
        return;
      }
      final versionKey = '$_clientVersionLabel+$_clientVersionCode';
      if (_lastUpdateCleanupNoticeVersion == versionKey) {
        return;
      }
      _lastUpdateCleanupNoticeVersion = versionKey;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final context = _navigatorKey.currentContext;
        if (!mounted || context == null) return;
        AppNotice.show(
          context,
          AppLocalizations.of(
            context,
          ).updatesDeleteCachedApkDone(result.deletedFiles),
          tone: AppNoticeTone.success,
        );
      });
    } catch (error) {
      AppLogStore.warning('updates', 'installed update cleanup failed: $error');
    } finally {
      _updateCleanupInFlight = false;
    }
  }

  Future<void> _installOfferedUpdate() async {
    final context = _navigatorKey.currentState?.overlay?.context;
    final offer = _appUpdateOffer.value;
    if (context == null || offer == null) return;
    await launchUpdateInstaller(
      context: context,
      service: _appUpdateService,
      runtime: _singboxRuntime,
      isCurrent: () => mounted && identical(_appUpdateOffer.value, offer),
    );
  }

  Future<T> _runSubscriptionOperationWithWarning<T>(
    Future<T> operation, {
    required String slowMessage,
    required String timeoutMessage,
  }) async {
    var completed = false;
    final slowTimer = Timer(_subscriptionOperationSoftWarningDelay, () {
      if (!completed && mounted) {
        _showAppSnackBar(slowMessage);
      }
    });
    try {
      return await operation;
    } on TimeoutException {
      throw _LocalizedSubscriptionError(timeoutMessage);
    } finally {
      completed = true;
      slowTimer.cancel();
    }
  }

  String _userFacingSubscriptionError(Object error, AppLocalizations l10n) {
    if (error is _LocalizedSubscriptionError) {
      return error.message;
    }
    return subscriptionErrorMessage(error, l10n);
  }

  Future<void> _refreshActiveSubscription() async {
    if (_activeProfileRefreshInFlight) {
      return;
    }
    final subscription = _activeSubscription;
    final context = _navigatorKey.currentContext;
    if (subscription == null || context == null) {
      return;
    }
    final l10n = AppLocalizations.of(context);
    if (!subscription.hasRefreshableSources) {
      _showAppSnackBar(l10n.refreshActiveSubscriptionUnavailable);
      return;
    }

    _haptic();
    setState(() {
      _activeProfileRefreshInFlight = true;
    });
    try {
      final updated = await _runSubscriptionOperationWithWarning(
        SubscriptionStore.refresh(
          subscription.id,
          operationTimeout: _subscriptionOperationTimeout,
          allowInsecureTls: _allowUntrustedSubscriptionCertificates,
          onRouteAttempt: _handleSubscriptionRouteAttempt,
        ),
        slowMessage: l10n.subscriptionOperationSlowWarning,
        timeoutMessage: l10n.subscriptionOperationTimeout,
      );
      await _reloadRefreshedActiveSubscription(subscription, updated);
      if (!mounted) {
        return;
      }
      _showAppSnackBar(l10n.activeSubscriptionRefreshComplete(updated.name));
      if (_activeProfileId == updated.id &&
          updated.effectiveSources.length == 1 &&
          updated.hasRefreshableSources) {
        await _offerLikelyHwidFix(updated);
      }
    } catch (error) {
      if (mounted) {
        _showAppSnackBar(_userFacingSubscriptionError(error, l10n));
      }
    } finally {
      if (mounted) {
        setState(() {
          _activeProfileRefreshInFlight = false;
        });
      }
    }
  }

  Future<void> _reloadRefreshedActiveSubscription(
    Subscription before,
    Subscription updated,
  ) async {
    if (!mounted || _activeProfileId != updated.id) return;
    if (await _reloadRefreshedMetadataOnly(expectedId: updated.id)) return;
    if (!mounted || _activeProfileId != updated.id) return;
    final runtimeChanged =
        await SubscriptionRuntimeController.runtimeChangedInBackground(
          before,
          updated,
        );
    if (!mounted || _activeProfileId != updated.id) return;
    // Labels and country policy can change the generated config without
    // changing the runtime fingerprint used to decide whether to restart.
    final applyRuntime =
        runtimeChanged ||
        before.payloadRevision.isEmpty ||
        before.payloadRevision != updated.payloadRevision ||
        before.markAllServersRussia != updated.markAllServersRussia ||
        !listEquals(
          [
            for (final chain in before.proxyChains)
              (chain.name, chain.targetName, chain.targetCountry),
          ],
          [
            for (final chain in updated.proxyChains)
              (chain.name, chain.targetName, chain.targetCountry),
          ],
        );
    await _reloadSubscriptions(
      expectedActiveProfileId: updated.id,
      preferredSubscriptionId: updated.id,
      preferredProxyTag: _validSelectedProxyTagForSubscription(
        updated,
        _selectedProxyTag,
      ),
      applyRuntime: applyRuntime,
      logSkippedRuntimeConfig: false,
      resetRuntimeState: runtimeChanged,
      restartRuntimeOnApply: _connected && runtimeChanged,
      urlTestAfterApply: _connected && runtimeChanged,
    );
  }

  Future<bool> _reloadRefreshedMetadataOnly({
    required String expectedId,
  }) async {
    final previous = _activeSubscription;
    if (previous == null ||
        previous.id != expectedId ||
        previous.payloadRevision.isEmpty ||
        previous.outbounds.isEmpty) {
      return false;
    }
    final resolved = await _subscriptionCoordinator.resolveMetadata(
      activeSubscriptionId: expectedId,
      selectedProxyTag: _selectedProxyTag,
      preferSelectedProxyTag: true,
    );
    if (!mounted ||
        !_foregroundLifecycleActive ||
        resolved.normalized.activeSubscriptionId != expectedId ||
        resolved.normalized.selectedProxyTag != _selectedProxyTag) {
      return false;
    }
    final active = _activeSubscription;
    final latest = resolved.subscriptions.firstWhere(
      (sub) => sub.id == expectedId,
    );
    if (active == null ||
        active.id != expectedId ||
        active.payloadRevision != latest.payloadRevision ||
        active.outbounds.isEmpty ||
        active.markAllServersRussia != latest.markAllServersRussia ||
        active.showGroupMembers != latest.showGroupMembers ||
        !mapEquals(active.proxyPins, latest.proxyPins) ||
        !mapEquals(
          active.urlTestConfig.toMap(),
          latest.urlTestConfig.toMap(),
        ) ||
        jsonEncode(active.proxyChains.map((chain) => chain.toMap()).toList()) !=
            jsonEncode(
              latest.proxyChains.map((chain) => chain.toMap()).toList(),
            )) {
      return false;
    }

    final subscriptions = [
      for (final sub in resolved.subscriptions)
        if (sub.id == expectedId) sub.withHydratedPayload(active) else sub,
    ];
    setState(() {
      ref
          .read(subscriptionCatalogProvider.notifier)
          .replace(
            subscriptions: subscriptions,
            activeProfileId: expectedId,
            selectedProxyTag: _selectedProxyTag,
          );
      _applyMetadataActiveProfile(
        subscriptions,
        expectedId,
        clearProxyCache: false,
      );
    });
    _startSubscriptionAutoRefresh();
    return true;
  }

  String _validSelectedProxyTagForSubscription(
    Subscription subscription,
    String preferredTag,
  ) {
    return _proxySelection.validSelectedProxyTagForSubscription(
      subscription,
      preferredTag,
    );
  }

  Future<void> _showTrafficDashboard({bool serverNetworkFirst = false}) async {
    final context = _navigatorKey.currentContext;
    if (context == null || _trafficDashboardSheetOpen) {
      return;
    }
    _trafficDashboardSheetOpen = true;
    _serverConnectionInfo.value = _currentServerConnectionInfo();
    _appTrafficMonitor.openDashboard();
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        enableDrag: true,
        isDismissible: true,
        useSafeArea: false,
        builder: (context) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.88,
          minChildSize: 0.32,
          maxChildSize: 0.94,
          builder: (context, scrollController) => TrafficDashboardPage(
            snapshotListenable:
                _appTrafficMonitor.trafficDashboardSnapshotNotifier,
            scrollController: scrollController,
            publicIpController: _publicIpController,
            serverConnectionListenable: _serverConnectionInfo,
            serverIpMetadataController: _serverIpMetadataController,
            onRefreshServerIp: _refreshActiveProxyIp,
            initialSection: serverNetworkFirst
                ? TrafficDashboardSection.serverNetwork
                : TrafficDashboardSection.traffic,
          ),
        ),
      );
    } finally {
      _trafficDashboardSheetOpen = false;
      _appTrafficMonitor.closeDashboard();
    }
  }

  Future<void> _offerLikelyHwidFix(Subscription subscription) async {
    if (!SubscriptionStore.likelyRequiresHwidEnable(subscription)) {
      return;
    }
    final context = _navigatorKey.currentContext;
    if (context == null) {
      return;
    }
    final l10n = AppLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.subscriptionLikelyRequiresHwidTitle),
        content: Text(l10n.subscriptionLikelyRequiresHwidMessage),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(AppLocalizations.of(dialogContext).cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.subscriptionLikelyRequiresHwidAction),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }
    await _enableHwidAndRefreshSubscription(subscription.id);
  }

  Future<void> _enableHwidAndRefreshSubscription(String subscriptionId) async {
    final current = await SubscriptionStore.getInBackground(subscriptionId);
    if (current == null) {
      return;
    }
    final info = current.info ?? const SubscriptionInfo();
    await SubscriptionStore.saveMetadata(
      current.copyWith(info: info.copyWith(requireHwid: true)),
    );
    if (!mounted) {
      return;
    }
    final currentContext = _navigatorKey.currentContext;
    if (currentContext == null || !currentContext.mounted) {
      return;
    }
    final l10n = AppLocalizations.of(currentContext);
    final updated = await _runSubscriptionOperationWithWarning(
      SubscriptionStore.refresh(
        subscriptionId,
        operationTimeout: _subscriptionOperationTimeout,
        allowInsecureTls: _allowUntrustedSubscriptionCertificates,
        onRouteAttempt: _handleSubscriptionRouteAttempt,
      ),
      slowMessage: l10n.subscriptionOperationSlowWarning,
      timeoutMessage: l10n.subscriptionOperationTimeout,
    );
    await _reloadRefreshedActiveSubscription(current, updated);
    if (!mounted) {
      return;
    }
    _showAppSnackBar(l10n.subscriptionHwidEnabledAndUpdated);
    if (_activeProfileId == updated.id &&
        SubscriptionStore.likelyRequiresHwidEnable(updated)) {
      unawaited(_offerLikelyHwidFix(updated));
    }
  }

  Future<void> _bootstrap() async {
    try {
      await _bootstrapInternal();
    } catch (error, stackTrace) {
      if (!Platform.isWindows) rethrow;
      _showWindowsStorageFailure(error, stackTrace);
    }
  }

  void _showWindowsStorageFailure(Object error, StackTrace stackTrace) {
    // Do not persist a partially hydrated state after storage failed. This
    // also keeps disposal from reading providers for a pending debounce.
    _saveStateDebounceTimer?.cancel();
    _saveStateDebounceTimer = null;
    AppLogStore.error(
      'Windows storage',
      'Storage startup failed: $error\n$stackTrace',
    );
    if (mounted) {
      setState(() {
        _storageBootstrapFailed = true;
        _ready = false;
      });
    }
  }

  Future<void> _bootstrapInternal() async {
    final bootstrapStopwatch = Stopwatch()..start();
    late final AppBootstrapResult bootstrap;
    try {
      bootstrap = await _bootstrapController.load(
        providedStore: widget.store,
        deferCoreCapabilities: Platform.isAndroid,
      );
    } catch (error, stackTrace) {
      AppLogStore.error(
        'bootstrap',
        'Fatal bootstrap failure: $error\n$stackTrace',
      );
      if (!mounted) {
        return;
      }
      if (Platform.isWindows) rethrow;
      setState(() {
        _ready = true;
      });
      return;
    }
    final criticalBootstrapMs = bootstrapStopwatch.elapsedMilliseconds;
    final store = bootstrap.store;
    final ownsStore = bootstrap.ownsStore;
    final state = bootstrap.state;
    final adBlockStatus = bootstrap.adBlockStatus;
    final russiaRouteDataStatus = bootstrap.russiaRouteDataStatus;
    final appVersionInfo = bootstrap.appVersionInfo;
    final coreCapabilities = bootstrap.coreCapabilities;
    final pendingCoreConfigMigration = bootstrap.pendingCoreConfigMigration;
    final useInMemoryBootstrap = bootstrap.usesInMemoryStore;
    _latencyCoordinator.updateCapabilities(coreCapabilities);
    AppLogStore.info(
      'sing-box',
      'core capabilities api=${coreCapabilities.apiVersion} '
          'version=${coreCapabilities.coreVersion.isEmpty ? 'legacy' : coreCapabilities.coreVersion}',
    );

    const progressiveBlurEnabled = false;

    final resolvedSubscriptions = useInMemoryBootstrap
        ? const ResolvedSubscriptions(
            subscriptions: <Subscription>[],
            normalized: SubscriptionRuntimeSelection(
              activeSubscriptionId: '',
              selectedProxyTag: '',
            ),
          )
        : await _subscriptionCoordinator.resolveMetadata(
            activeSubscriptionId: state.activeProfileId,
            selectedProxyTag: state.selectedProxyTag,
            preferSelectedProxyTag: state.selectedProxyTag.trim().isNotEmpty,
          );
    final metadataResolveMs =
        bootstrapStopwatch.elapsedMilliseconds - criticalBootstrapMs;
    final subscriptions = resolvedSubscriptions.subscriptions;
    final normalized = resolvedSubscriptions.normalized;

    if (!mounted) {
      if (ownsStore) {
        await store.close();
      }
      return;
    }

    setState(() {
      _pendingCoreConfigMigration = pendingCoreConfigMigration;
      _splitRoutingResetSession = SplitRoutingResetSession(
        pending: state.splitRoutingResetPending,
      );
      _store = store;
      _ownsStore = ownsStore;
      _clientVersionLabel = appVersionInfo.displayVersion;
      _clientVersionCode = appVersionInfo.updateBuildNumber;
      _clientPackageName = appVersionInfo.packageName;
      _ready = true;
      _onboardingCompleted = state.onboardingCompleted;
      _acceptedLegalVersion = state.acceptedLegalVersion;
      _acceptedLegalAtMillis = state.acceptedLegalAtMillis;
      ref
          .read(subscriptionCatalogProvider.notifier)
          .replace(
            subscriptions: subscriptions,
            activeProfileId: normalized.activeSubscriptionId,
            selectedProxyTag: normalized.selectedProxyTag,
          );
      ref
          .read(appSettingsProvider.notifier)
          .hydrate(
            state,
            progressiveBlurEnabledOverride: progressiveBlurEnabled,
          );
      AppLogStore.info(
        'settings',
        'settings hydrated autoCheckServers=${state.autoCheckServers}',
      );
      _russiaRouteDataStatus = russiaRouteDataStatus;
      ref.read(adBlockStatusProvider.notifier).update(adBlockStatus);
      ref
          .read(russiaRouteDataStatusProvider.notifier)
          .update(russiaRouteDataStatus);
      _setConnectionPhase(AppConnectionPhase.idle);
      _refreshThemeCache();
      _applyMetadataActiveProfile(
        subscriptions,
        normalized.activeSubscriptionId,
        clearProxyCache: true,
      );
    });
    _lastAppliedSettingsState = _currentSettingsState();
    final deferredCore = bootstrap.deferredCoreCapabilities;
    if (deferredCore != null) {
      final coreTimer = Stopwatch()..start();
      _startupCoreReady = deferredCore.then((capabilities) {
        if (!mounted) return LibboxCapabilities.incompatible;
        // Plan against current settings, not the pre-frame startup snapshot:
        // the user can already browse and edit settings during the handshake.
        final current = _currentSettingsState();
        final migration = CoreConfigMigration.plan(
          state: current,
          capabilities: capabilities,
        );
        setState(() {
          _latencyCoordinator.updateCapabilities(capabilities);
          if (migration.requiresValidation) {
            _pendingCoreConfigMigration = migration;
            ref
                .read(appSettingsProvider.notifier)
                .hydrate(
                  migration.state.copyWith(
                    coreConfigSchemaVersion: current.coreConfigSchemaVersion,
                  ),
                  progressiveBlurEnabledOverride: false,
                );
          }
        });
        AppLogStore.info(
          'bootstrap performance',
          'coreDeferredMs=${coreTimer.elapsedMilliseconds} '
              'compatible=${capabilities.isCompatible}',
        );
        return capabilities;
      });
    }
    if (!useInMemoryBootstrap) {
      _scheduleDeferredBootstrapStatuses(
        includeAdBlock: state.adBlockEnabled,
        includeRussiaRouteData: state.useRussiaRouteData,
      );
    }
    if (!useInMemoryBootstrap && normalized.activeSubscriptionId.isNotEmpty) {
      // Keep the first frame metadata-only. Opening the encrypted payload box
      // and building thousands of proxy view models is intentionally delayed
      // until Flutter has presented the home screen.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          if (Platform.isWindows) {
            unawaited(() async {
              try {
                await SubscriptionStore.ensurePayloadReady();
                await _ensureActiveSubscriptionHydratedForRuntime();
              } catch (error, stackTrace) {
                _showWindowsStorageFailure(error, stackTrace);
              }
            }());
          } else {
            unawaited(SubscriptionStore.ensurePayloadReady());
            unawaited(_ensureActiveSubscriptionHydratedForRuntime());
          }
        }
      });
    }
    unawaited(_syncQuickSettingsTileLabel());
    AppLogStore.info('sing-box', 'startup');
    unawaited(_syncRuntimeFlags());
    _startSingboxEvents();
    if (_foregroundLifecycleActive) {
      _startSubscriptionAutoRefresh();
      if (!useInMemoryBootstrap) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_foregroundLifecycleActive) return;
          _refreshOverdueOnEntryPending = true;
          _startSubscriptionAutoRefresh(syncBackground: true);
        });
        unawaited(_checkForClientUpdatesIfDue());
      }
    }
    final readyMs = bootstrapStopwatch.elapsedMilliseconds;
    AppLogStore.info(
      'bootstrap performance',
      'readyMs=$readyMs '
          'criticalBootstrapMs=$criticalBootstrapMs '
          'metadataResolveMs=$metadataResolveMs '
          'metadataSubscriptions=${subscriptions.length} '
          'activePayloadDeferred=${!useInMemoryBootstrap && subscriptions.isNotEmpty}',
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        final readyFrameMs = bootstrapStopwatch.elapsedMilliseconds;
        bootstrapStopwatch.stop();
        AppLogStore.info('bootstrap performance', 'readyFrameMs=$readyFrameMs');
      } else {
        bootstrapStopwatch.stop();
      }
    });
    if (_deepLinkImportCoordinator.hasPendingImport && _onboardingCompleted) {
      unawaited(_deepLinkImportCoordinator.drainPendingImports());
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_finishStartupNotices());
      }
    });

    final inboundSettingsMigrated =
        (!state.vpnInboundEnabled && !state.proxyInboundEnabled) ||
        state.proxyMixedListen !=
            (state.proxyAllowLan ? '0.0.0.0' : '127.0.0.1') ||
        !isValidProxyUsername(state.proxyUsername) ||
        !isValidProxyPassword(state.proxyPassword);
    if (normalized.activeSubscriptionId != state.activeProfileId ||
        normalized.selectedProxyTag != state.selectedProxyTag ||
        inboundSettingsMigrated) {
      _saveStateSoon();
    }
  }

  Future<void> _retryWindowsStorage() async {
    try {
      final ownedStore = _ownsStore ? _store : null;
      if (ownedStore != null) {
        await _stateSaveQueue.idle;
        await ownedStore.close();
        _store = null;
        _ownsStore = false;
      }
      await SubscriptionStore.close();
      if (!mounted) return;
      setState(() => _storageBootstrapFailed = false);
      await _bootstrap();
    } catch (error, stackTrace) {
      _showWindowsStorageFailure(error, stackTrace);
    }
  }

  Future<void> _maybeAutoConnectOnLaunch() async {
    if (!Platform.isWindows && _splitRoutingResetSession.suppressAutoConnect) {
      return;
    }
    if (_launchAutoConnectAttempted ||
        (!Platform.isAndroid && !Platform.isWindows)) {
      return;
    }
    _launchAutoConnectAttempted = true;
    final enabled = Platform.isWindows
        ? _settings.windowsModes.connectOnLaunch
        : _settings.autoConnectOnLaunch;
    if (!enabled) return;
    await _syncRuntimeState();
    if (!mounted ||
        !shouldAutoConnectOnLaunch(
          enabled: enabled,
          onboardingCompleted: _onboardingCompleted,
          legalAccepted: _legalAccepted,
          hasActiveProfile: _activeProfileId.isNotEmpty,
          vpnInboundEnabled: _vpnInboundEnabled,
          runtimeActive: _runtimeActiveOrRequested,
          isWindows: Platform.isWindows,
        )) {
      return;
    }
    AppLogStore.info('runtime', 'auto-connect requested on app launch');
    await _startConnection(source: 'auto_launch');
  }

  Future<void> _finishStartupNotices() async {
    await _handleSplitRoutingReset();
    if (!mounted || _splitRoutingResetSession.pending) return;
    await _maybeShowHwidDefaultNotice();
    if (mounted) await _maybeAutoConnectOnLaunch();
  }

  Future<void> _handleSplitRoutingReset() async {
    if (!_ready || !mounted || !_splitRoutingResetSession.pending) return;
    try {
      final openSettings = await _splitRoutingResetSession.handle(
        stop: () async {
          _cancelAutomaticRuntimeRecovery('split_routing_reset');
          _runtimeIntent.suppressQueuedRestart();
          _configCoordinator.cancelPendingWork(reason: 'split routing reset');
          if (!await _performRuntimeStop(reason: 'split_routing_reset')) {
            return false;
          }
          await _configCoordinator.invalidateCachedRuntimeConfig();
          return true;
        },
        showNotice: () async {
          final context = _navigatorKey.currentContext;
          if (!mounted || context == null || !context.mounted) return null;
          final l10n = AppLocalizations.of(context);
          return showDialog<bool>(
            context: context,
            barrierDismissible: false,
            builder: (c) => AlertDialog(
              title: Text(l10n.splitRoutingResetTitle),
              content: Text(l10n.splitRoutingResetMessage),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(c, false),
                  child: Text(l10n.splitRoutingLater),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(c, true),
                  child: Text(l10n.splitRoutingConfigure),
                ),
              ],
            ),
          );
        },
        acknowledge: () async {
          // Replace the invalidated native tile snapshot, but never start VPN.
          if (_activeProfileId.isNotEmpty) {
            if (!await _ensureActiveSubscriptionHydratedForRuntime()) {
              throw StateError(
                'Active profile could not be loaded for split routing reset',
              );
            }
            final build = await _configCoordinator
                .buildCurrentSingboxConfigInBackground();
            if (build == null || !build.hasPreparedConfig) {
              throw StateError(
                'Split routing reset config was superseded or unavailable',
              );
            }
            await _configCoordinator.promotePreparedConfigBuild(build);
          }
          ref.read(appSettingsProvider.notifier).mutate((controller) {
            controller.splitRoutingResetPending = false;
            return const AppSettingsChange(changed: true);
          });
          final state = _currentSettingsState();
          try {
            await _persistState();
          } catch (_) {
            if (mounted) {
              ref.read(appSettingsProvider.notifier).mutate((controller) {
                controller.splitRoutingResetPending = true;
                return const AppSettingsChange(changed: true);
              });
            }
            await _configCoordinator.invalidateCachedRuntimeConfig();
            rethrow;
          }
          if (!mounted) return;
          _lastAppliedSettingsState = state;
          _runtimeIntent.clearQueuedRestartSuppression();
        },
      );
      if (openSettings == true && mounted) {
        await _navigatorKey.currentState?.push<void>(
          MaterialPageRoute(
            builder: (_) =>
                const SettingsSplitRoutingPage(showResetExplanation: true),
          ),
        );
      }
      if (mounted && !_splitRoutingResetSession.pending) {
        _startSubscriptionAutoRefresh();
      }
    } catch (error) {
      AppLogStore.error('split routing reset', 'Reset remains pending: $error');
      if (mounted) {
        final context = _navigatorKey.currentContext;
        if (context != null && context.mounted) {
          _showAppSnackBar(
            AppLocalizations.of(context).splitRoutingResetFailed,
          );
        }
      }
    }
  }

  void _scheduleDeferredBootstrapStatuses({
    required bool includeAdBlock,
    required bool includeRussiaRouteData,
  }) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      unawaited(
        _refreshDeferredBootstrapStatuses(
          includeAdBlock: includeAdBlock,
          includeRussiaRouteData: includeRussiaRouteData,
        ),
      );
    });
  }

  Future<void> _refreshDeferredBootstrapStatuses({
    required bool includeAdBlock,
    required bool includeRussiaRouteData,
  }) async {
    if (includeAdBlock) unawaited(_ensureAdBlockStatusLoaded());
    if (!includeRussiaRouteData) return;
    final previous = _russiaRouteDataStatus;
    final statuses = await _bootstrapController.loadDeferredStatuses(
      includeAdBlock: false,
    );
    if (!mounted || !identical(previous, _russiaRouteDataStatus)) {
      return;
    }
    setState(() {
      _russiaRouteDataStatus = statuses.russiaRouteDataStatus;
      ref
          .read(russiaRouteDataStatusProvider.notifier)
          .update(statuses.russiaRouteDataStatus);
    });
    if (_useRussiaRouteData && _russiaRouteDataStatus.needsBundledInstall) {
      await _ensureBundledRussiaRules();
    }
  }

  Future<void> _ensureAdBlockStatusLoaded() =>
      _adBlockStatusLoad ??= _loadAdBlockStatus();

  Future<void> _loadAdBlockStatus() async {
    final previous = ref.read(adBlockStatusProvider);
    if (previous.available) return;
    final statuses = await _bootstrapController.loadDeferredStatuses(
      includeRussiaRouteData: false,
    );
    if (mounted && identical(ref.read(adBlockStatusProvider), previous)) {
      ref.read(adBlockStatusProvider.notifier).update(statuses.adBlockStatus);
    }
  }

  AppSettingsState _currentSettingsState() {
    return _settings.toState(
      onboardingCompleted: _onboardingCompleted,
      acceptedLegalVersion: _acceptedLegalVersion,
      acceptedLegalAtMillis: _acceptedLegalAtMillis,
      activeProfileId: _activeProfileId,
      selectedProxyTag: _selectedProxyTag,
    );
  }

  Future<void> _bindLegacyProxyExclusions() async {
    var changed = false;
    final previous = _settings.proxyExclusionsByProfile;
    final migrated = <String, ProxyExclusionRules>{};
    for (final entry in _settings.proxyExclusionsByProfile.entries.toList()) {
      if (entry.value.legacyTagsBound || entry.value.excludedTags.isEmpty) {
        continue;
      }
      final metadata = _subscriptions
          .where((s) => s.id == entry.key)
          .firstOrNull;
      if (metadata == null) continue;
      final hydrated = await SubscriptionStore.withPayloadInBackground(
        metadata,
      );
      if (!mounted) return;
      if (!identical(
        _settings.proxyExclusionsByProfile[entry.key],
        entry.value,
      )) {
        continue;
      }
      _settings.proxyExclusionsByProfile = Map.unmodifiable({
        ..._settings.proxyExclusionsByProfile,
        entry.key: entry.value.bindLegacyTags(hydrated),
      });
      migrated[entry.key] = _settings.proxyExclusionsByProfile[entry.key]!;
      changed = true;
    }
    if (changed && mounted) {
      _rebuildDerivedCaches();
      try {
        await _persistState();
      } catch (_) {
        _settings.proxyExclusionsByProfile = Map.unmodifiable({
          ..._settings.proxyExclusionsByProfile,
          for (final entry in migrated.entries)
            if (identical(
              _settings.proxyExclusionsByProfile[entry.key],
              entry.value,
            ))
              entry.key: previous[entry.key]!,
        });
        _rebuildDerivedCaches();
        rethrow;
      }
      _lastAppliedSettingsState =
          (_lastAppliedSettingsState ?? _currentSettingsState()).copyWith(
            proxyExclusionsByProfile: _settings.proxyExclusionsByProfile,
          );
    }
  }

  Future<void> _persistState() async {
    final store = _store;
    if (store == null) return;
    _saveStateDebounceTimer?.cancel();
    _saveStateDebounceTimer = null;
    await _stateSaveQueue.add(_currentSettingsState());
  }

  Future<bool> _applyImportedSettingsState(AppSettingsState state) {
    return _applySettingsState(state, configReason: 'settings backup imported');
  }

  Future<bool> _applySettingsState(
    AppSettingsState state, {
    required String configReason,
  }) async {
    final previousState = _lastAppliedSettingsState ?? _currentSettingsState();
    setState(() {
      ref
          .read(appSettingsProvider.notifier)
          .hydrate(state, progressiveBlurEnabledOverride: false);
      _refreshThemeCache();
    });
    final result = await _configCoordinator.emitCurrentConfigLogAsync(
      configReason,
      restartRuntime: true,
      applyWhenNativeRunning: true,
      forceFullServiceRestart: true,
    );
    if (!mounted) return false;
    if (!result.success) {
      _restoreAppliedSettings(previousState, reason: result.error);
      return false;
    }
    _lastAppliedSettingsState = _currentSettingsState();
    await _persistState();
    await _syncRuntimeFlags();
    return true;
  }

  Future<void> _importBackupSubscriptions(
    List<Subscription> importedSubscriptions,
  ) async {
    final controller = SubscriptionProfileImportController(
      loadExisting: SubscriptionStore.getAllMetadataInBackground,
      save: SubscriptionStore.saveImportedProfile,
      onApplied: () => _reloadSubscriptions(
        preferredSubscriptionId: _activeProfileId,
        preferredProxyTag: _selectedProxyTag,
        applyRuntime: false,
      ),
    );
    await controller.apply(importedSubscriptions);
  }

  void _haptic() {
    if (_hapticEnabled) {
      HapticFeedback.lightImpact();
    }
  }

  void _saveStateSoon() {
    _saveStateDebounceTimer?.cancel();
    _saveStateDebounceTimer = Timer(const Duration(milliseconds: 150), () {
      _saveStateDebounceTimer = null;
      if (mounted) {
        unawaited(_persistState());
      }
    });
  }

  void _applySettingsChange(AppSettingsChange Function() mutate) {
    final previousState = _lastAppliedSettingsState ?? _currentSettingsState();
    final change = ref
        .read(appSettingsProvider.notifier)
        .mutate((_) => mutate());
    if (!change.changed) {
      return;
    }
    setState(() {
      if (change.refreshTheme) {
        _refreshThemeCache();
      }
      if (change.scheduleLocationRefresh) {
        _proxyLocationCoordinator.invalidateSignature();
      }
    });
    if (change.publishTraffic) {
      _publishTrafficDashboardSnapshot();
    }
    final configReason = change.configReason;
    if (configReason != null) {
      _scheduleSettingsConfigTransaction(
        change: change,
        previousState: previousState,
      );
    } else if (_pendingSettingsConfigApplyGeneration == 0) {
      _lastAppliedSettingsState = _currentSettingsState();
      _saveStateSoon();
    }
    if (change.pumpLocationLookupWaiters) {
      _proxyLocationCoordinator.pumpLocationLookupWaiters();
    }
    if (change.scheduleLocationRefresh) {
      _proxyLocationCoordinator.scheduleBestOutboundLocationRefresh();
    }
    if (change.syncRuntimeFlags) {
      unawaited(_syncRuntimeFlags());
    }
  }

  void _scheduleSettingsConfigTransaction({
    required AppSettingsChange change,
    required AppSettingsState previousState,
  }) {
    final generation = _beginSettingsConfigTransaction(change);
    _settingsConfigApplyTimer = Timer(const Duration(milliseconds: 140), () {
      _settingsConfigApplyTimer = null;
      unawaited(
        _runSettingsConfigTransaction(
          change: change,
          previousState: previousState,
          generation: generation,
        ),
      );
    });
  }

  int _beginSettingsConfigTransaction(AppSettingsChange change) {
    _settingsConfigApplyTimer?.cancel();
    _settingsConfigApplyTimer = null;
    _configCoordinator.cancelPendingWork(reason: 'settings superseded');
    _pendingSettingsFullRestart |= change.forceFullServiceRestart;
    return _pendingSettingsConfigApplyGeneration =
        ++_settingsConfigApplyGeneration;
  }

  Future<bool> _runSettingsConfigTransaction({
    required AppSettingsChange change,
    required AppSettingsState previousState,
    required int generation,
  }) async {
    if (_offlineUrlTestSession != null && !_offlineUrlTestSession!.isTerminal) {
      if (!await _cancelOfflineProbeForConfigChange('settings_changed')) {
        if (mounted && generation == _settingsConfigApplyGeneration) {
          _pendingSettingsConfigApplyGeneration = 0;
          _pendingSettingsFullRestart = false;
          _restoreAppliedSettings(
            previousState,
            reason: 'offline probe cancellation failed',
          );
        }
        return false;
      }
    }
    final reason = change.configReason ?? 'settings changed';
    final fakeIpChanged =
        previousState.experimentalFakeIpEnabled != _experimentalFakeIpEnabled;
    final result = await _configCoordinator.emitCurrentConfigLogAsync(
      reason,
      restartRuntime: change.restartRuntime,
      applyWhenNativeRunning: true,
      forceFullServiceRestart: _pendingSettingsFullRestart || fakeIpChanged,
      refreshCachedConfig:
          change.refreshCachedConfig ||
          previousState.adBlockEnabled != _adBlockEnabled ||
          reason == 'split routing settings changed' ||
          fakeIpChanged,
    );
    if (!mounted || generation != _settingsConfigApplyGeneration) {
      return false;
    }
    _pendingSettingsConfigApplyGeneration = 0;
    _pendingSettingsFullRestart = false;
    if (result.success) {
      _lastAppliedSettingsState = _currentSettingsState();
      try {
        await _persistState();
      } catch (error) {
        AppLogStore.error('settings transaction', 'Persistence failed: $error');
        return false;
      }
      AppLogStore.info(
        'settings transaction',
        'applied reason=$reason configGeneration=$generation '
            'runtimeGeneration=${result.runtimeGeneration}',
      );
      return true;
    }
    if (result.superseded) {
      _restoreAppliedSettings(
        previousState,
        reason: 'settings apply superseded',
      );
      return false;
    }
    _restoreAppliedSettings(
      _lastAppliedSettingsState ?? previousState,
      reason: result.error,
    );
    AppLogStore.warning(
      'settings transaction',
      'rolled back reason=$reason configGeneration=$generation '
          'error=${result.error}',
    );
    return false;
  }

  void _restoreAppliedSettings(
    AppSettingsState state, {
    required String reason,
  }) {
    if (!mounted) return;
    setState(() {
      ref
          .read(appSettingsProvider.notifier)
          .hydrate(state, progressiveBlurEnabledOverride: false);
      _refreshThemeCache();
      _proxyLocationCoordinator.invalidateSignature();
    });
    _lastAppliedSettingsState = state;
    _publishTrafficDashboardSnapshot(force: true);
    unawaited(_syncRuntimeFlags());
    unawaited(_persistState());
    AppLogStore.warning(
      'settings transaction',
      'restored last applied settings error=$reason',
    );
  }

  bool get _foregroundLifecycleActive =>
      _appLifecycleState == AppLifecycleState.resumed;

  bool get _connectionBusy => switch (_connectionPhase) {
    AppConnectionPhase.preparing ||
    AppConnectionPhase.configuring ||
    AppConnectionPhase.reconfiguring ||
    AppConnectionPhase.starting ||
    AppConnectionPhase.stopping ||
    AppConnectionPhase.recovering => true,
    _ => false,
  };

  String _connectionButtonStatusLabel(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (_connected) {
      if (_proxySelection.hasPendingRuntimeSelection) {
        return l10n.proxySwitching;
      }
      if (_proxySelection.runtimeSelectionUnconfirmed) {
        return l10n.proxySelectionUnconfirmed;
      }
    }
    if (_resolvingLowestProxy) {
      return l10n.connectionStageSelectingProxy;
    }
    return switch (_connectionPhase) {
      AppConnectionPhase.preparing => l10n.connectionStagePreparing,
      AppConnectionPhase.configuring => l10n.connectionStageConfiguring,
      AppConnectionPhase.reconfiguring => l10n.connectionStageConfiguring,
      AppConnectionPhase.starting => l10n.connectionStageStarting,
      AppConnectionPhase.stopping => l10n.connectionStageStopping,
      AppConnectionPhase.recovering => l10n.connectionStageRecovering,
      AppConnectionPhase.connected => l10n.connected,
      _ => l10n.tapToConnect,
    };
  }

  bool get _effectiveProgressiveBlurEnabled => false;

  void _publishTrafficDashboardSnapshot({bool force = false}) {
    _serverConnectionInfo.value = _currentServerConnectionInfo();
    _appTrafficMonitor.publish(force: force);
  }

  ServerConnectionInfo _currentServerConnectionInfo() {
    final outbound = _currentResolvedActiveOutbound();
    final target = _connected && !_connectionBusy
        ? _currentActiveProxyIpTarget()
        : null;
    final confirmed =
        target != null &&
        _activeProxyIpController.snapshotTargetKey == target.key &&
        _activeProxyIp.outboundTag == target.outboundTag &&
        _activeProxyIp.source == ActiveProxyIpSource.external &&
        _activeProxyIp.hasKnownIp;
    return ServerConnectionInfo(
      key:
          '${_activeSubscription?.id}\n$_selectedProxyTag\n${target?.key ?? ''}',
      connected: _connected,
      outboundTag: outbound?.tag ?? '',
      selectedProxyTag: _selectedProxyTag,
      selectedProxyIsChain: _isProxyChainTag(_selectedProxyTag),
      presentedChildTag: _displayProxyCache?.selectedChildTag ?? '',
      presentedEndpoint: _displayProxyCache?.endpointLabel ?? '',
      name: outbound?.name.trim().isNotEmpty == true
          ? outbound!.name
          : outbound?.tag ?? '',
      countryCode: confirmed ? _activeProxyIp.countryCode ?? '' : '',
      exitIp: confirmed ? _activeProxyIp.ip?.trim() ?? '' : '',
      ipChecking:
          target != null && _activeProxyIp.state == ActiveProxyIpState.checking,
      endpointHost: outbound?.server ?? '',
      endpointPort: outbound?.port ?? 0,
      protocol: outbound?.type.toUpperCase() ?? '',
      transport: outbound == null ? '' : _transportLabel(outbound.config) ?? '',
      security: outbound == null ? '' : _securityLabel(outbound.config) ?? '',
    );
  }

  void _resetTrafficDashboardData() => _appTrafficMonitor.reset();

  void _setConnectionPhase(
    AppConnectionPhase phase, {
    bool retryScheduled = false,
  }) {
    _runtimeOperations.synchronizeSelection(_selectedProxyTag);
    final transition = _runtimeConnection.transitionTo(phase);
    if (mounted) {
      ref
          .read(vpnRuntimeStateProvider.notifier)
          .transitionTo(phase, retryScheduled: retryScheduled);
    }
    if (transition.becameConnected) {
      _publicIpController.invalidate();
      _connectedSince = DateTime.now();
    }
    if (transition.becameDisconnected) {
      _publicIpController.invalidate();
      _startupLatencyDeadline.resetForNextService();
      _startupGroupUrlTestNativeGeneration = 0;
      _urlTestInFlightNotifier.value = false;
      _deferredAutomaticUrlTest.clear();
      _periodicUrlTestDeadline.clear();
    }
    if (!_connected &&
        (phase == AppConnectionPhase.idle ||
            phase == AppConnectionPhase.failed)) {
      _connectedSince = null;
      _resetActiveProxyIpState();
    }
    if (transition.transitionStarted) {
      _pendingRuntimeGroups.clear();
      _lastRuntimeGroupSelection = null;
      _runtimeCommands.invalidate();
      _runtimeOperations.beginRuntimeTransition();
    } else if (transition.transitionFinished) {
      _runtimeOperations.finishRuntimeTransition(running: _connected);
    }
    if (!_connected) {
      _networkRecovery.clearInterfaceIssueWindow();
    }
    if (phase == AppConnectionPhase.connected ||
        phase == AppConnectionPhase.idle ||
        phase == AppConnectionPhase.failed ||
        phase == AppConnectionPhase.stopping) {
      _runtimeLifecycle.cancelStartWatchdog();
    }
    if (_runtimeTransitionInProgress) {
      _proxyRuntime.beginTransition();
    } else {
      _proxyRuntime.endTransition();
    }
    _runtimeRecovery.setRetryScheduled(retryScheduled);
    if (phase == AppConnectionPhase.connected) {
      scheduleMicrotask(_replayPendingRuntimeGroups);
    } else if (phase == AppConnectionPhase.idle ||
        phase == AppConnectionPhase.failed ||
        phase == AppConnectionPhase.stopping) {
      _pendingRuntimeGroups.clear();
      _lastRuntimeGroupSelection = null;
    }
    _serverConnectionInfo.value = _currentServerConnectionInfo();
  }

  void _applyActiveProxyIpSnapshot(ActiveProxyIpSnapshot snapshot) {
    final previousTag = _activeProxyIp.outboundTag;
    _activeProxyIp = snapshot;
    final display = _displayProxyCache;
    if (display != null) {
      _displayProxyCache = _withRuntimeProxyState(
        display,
        _proxySummariesByTagCache,
      );
    }
    _publishProxyRuntimeVisualStatesForTags({
      if (display != null) display.tag,
      previousTag,
      snapshot.outboundTag,
    });
    _publishTrafficDashboardSnapshot();
    _scheduleVpnNotificationSync();
  }

  void _publishActiveProxyIpSnapshot(ActiveProxyIpSnapshot snapshot) {
    if (!mounted) {
      _activeProxyIp = snapshot;
      return;
    }
    _applyActiveProxyIpSnapshot(snapshot);
  }

  void _resetActiveProxyIpState({bool rebuild = true}) {
    _activeProxyIpController.reset(
      onSnapshot: (snapshot) {
        _activeProxyIp = snapshot;
        if (rebuild) {
          _applyRuntimeStateToDerivedCaches();
        }
        _serverConnectionInfo.value = _currentServerConnectionInfo();
      },
    );
  }

  void _suspendForegroundWork() {
    unawaited(_syncRuntimeUiForeground(false));
    _proxyChainTargetSourceCache.clear();
    if (!_proxyPanelOpen) {
      _releaseFullProxyListCache(reason: 'app_backgrounded');
    }
    _resumeForegroundSyncTimer?.cancel();
    _subscriptionAutoRefreshTimer?.cancel();
    _activeProxyIpController.cancelPending();
    _proxyLocationCoordinator.reset();
    _appTrafficMonitor.suspendForegroundWork();
    _deferredAutomaticUrlTest.deferPending(
      reason: _groupUrlTestScheduler.pendingReason,
      fullSessionRunning: _fullUrlTestSessionRunning,
    );
    _groupUrlTestScheduler.cancel();
    // The in-flight URLTest sweep is deliberately left running. It is the
    // native core doing the work, and a full pass over a large profile takes
    // minutes; cancelling it here meant that switching apps or dimming the
    // screen threw away every measurement and restarted from the first server.
    _networkRecovery.cancelDecision();
    if (_invalidOutboundRetryScheduled && _runtimeDesiredByUser) {
      _runtimeIntent.deferRetryUntilResume();
    }
    _runtimeRecovery.cancelRetry();
  }

  void _resumeForegroundWork() {
    unawaited(_syncRuntimeUiForeground(true));
    _scheduleVpnNotificationSync();
    if (!mounted || !_ready) {
      return;
    }
    _resumeForegroundSyncTimer?.cancel();
    _startSubscriptionAutoRefresh(syncBackground: true);
    _resumeForegroundSyncTimer = Timer(
      const Duration(milliseconds: 350),
      () async {
        _resumeForegroundSyncTimer = null;
        if (!mounted || !_foregroundLifecycleActive) {
          return;
        }
        // Android installation starts a new process, and bootstrap already
        // refreshes version metadata plus stale update artifacts there. Repeating
        // package and file I/O on every foreground transition competes with the
        // first interactive frame after returning from recents.
        final reconciled = await _reconcileRuntimeAfterResume();
        if (!mounted || !_foregroundLifecycleActive || !reconciled) {
          return;
        }
        if (_connected) {
          _scheduleActiveOutboundIpRefresh(
            delay: const Duration(milliseconds: 700),
          );
          if (_locationLookupLimit > 0) {
            _proxyLocationCoordinator.scheduleBestOutboundLocationRefresh(
              delay: const Duration(seconds: 1),
            );
          }
        }
        if (_runtimeIntent.consumeRetryOnResume(connected: _connected)) {
          _scheduleInvalidOutboundRetry('resume lifecycle retry');
        }
      },
    );
  }

  Future<void> _syncRuntimeUiForeground(bool foreground) async {
    try {
      await _singboxRuntime.setRuntimeUiForeground(foreground);
    } catch (error) {
      AppLogStore.warning(
        'runtime',
        'failed to sync UI foreground=$foreground: $error',
      );
    }
  }

  Future<bool> _reconcileRuntimeAfterResume() async {
    AppLogStore.info('runtime', 'resume reconcile start');
    await _syncRuntimeFlags();
    if (!await _syncRuntimeState()) return false;
    if (!_connected || !_foregroundLifecycleActive) {
      return true;
    }
    final networkReady = await _networkInterfaceUsable(
      reason: 'resume_reconcile',
    );
    if (!networkReady) {
      _runtimeIntent.deferRetryUntilResume();
      AppLogStore.warning(
        'runtime',
        'resume reconcile postponed: no usable network interface',
      );
      return false;
    }
    if (_deferredAutomaticUrlTest.take(
      fullSessionRunning: _fullUrlTestSessionRunning,
    )) {
      _scheduleGroupUrlTest(
        reason: 'resume_deferred',
        delay: const Duration(milliseconds: 700),
      );
    } else if (_autoCheckServers &&
        !_fullUrlTestSessionRunning &&
        !_groupUrlTestScheduler.hasPendingWork) {
      _schedulePeriodicGroupUrlTest();
    }
    AppLogStore.debug('runtime', 'resume reconcile completed');
    return true;
  }

  void _setMemoryLimitEnabled(bool value, {bool warningDismissed = false}) {
    final previousEnabled = _memoryLimitEnabled;
    final previousDismissed = _memoryLimitWarningDismissed;
    _applySettingsChange(
      () => _settings.setMemoryLimitEnabled(
        value,
        warningDismissed: warningDismissed,
      ),
    );
    if (previousEnabled == _memoryLimitEnabled &&
        previousDismissed == _memoryLimitWarningDismissed) {
      return;
    }
    AppLogStore.info(
      'runtime',
      'memory limit setting changed enabled=$_memoryLimitEnabled '
          'warningDismissed=$_memoryLimitWarningDismissed',
    );
  }

  void _setUpdateInstallMode(AppUpdateInstallMode mode) {
    _applySettingsChange(() => _settings.setUpdateInstallMode(mode));
  }

  void _setUpdateChannel(AppUpdateChannel channel) {
    if (channel != _updateChannel) _appUpdateOffer.value = null;
    _applySettingsChange(() => _settings.setUpdateChannel(channel));
  }

  Future<void> _syncRuntimeFlags() {
    return _singboxRuntime.setRuntimeFlags(
      wakeLockEnabled: false,
      networkHeartbeatEnabled: true,
      networkHeartbeatIntervalSeconds: _networkHeartbeatIntervalSeconds,
      memoryLimitEnabled: _memoryLimitEnabled,
    );
  }

  bool get _automaticSubscriptionUpdatesBlocked =>
      _urlTestInFlight ||
      _latencyCoordinator.isRunning ||
      _latencyCoordinator.hasManualTargetChecks ||
      _offlineProbeRunning ||
      _manualUrlTestPreparing ||
      _automaticSubscriptionApplyInFlight ||
      _runtimeTransitionInProgress;

  AppUpdateDownloadOperation? get _activeAppUpdateDownload =>
      Platform.isAndroid ? _appUpdateService.activeDownload : null;

  Future<bool> _waitForAutomaticSubscriptionApply() async {
    if (_activeAppUpdateDownload != null) {
      AppLogStore.info(
        'subscription refresh',
        'automatic apply deferred until APK download completes',
      );
    } else if (_automaticSubscriptionUpdatesBlocked) {
      AppLogStore.info(
        'subscription refresh',
        'automatic apply deferred until URLTest/runtime transition completes',
      );
    }
    return _subscriptionApplyWait.wait(
      isBlocked: () => _automaticSubscriptionUpdatesBlocked,
      activeOperation: () {
        final download = _activeAppUpdateDownload;
        if (download != null) {
          return download.completed.then<void>(
            (_) {},
            onError: (Object _, StackTrace _) {},
          );
        }
        return _latencyCoordinator.isRunning
            ? _latencyCoordinator.waitForCurrentSession()
            : null;
      },
    );
  }

  void _startSubscriptionAutoRefresh({bool syncBackground = false}) {
    if (_splitRoutingResetSession.pending ||
        !mounted ||
        !_foregroundLifecycleActive ||
        !_ready) {
      _subscriptionAutoRefreshTimer?.cancel();
      return;
    }
    if (_settings.proxyExclusionsByProfile.entries.any(
      (entry) =>
          !entry.value.legacyTagsBound &&
          entry.value.excludedTags.isNotEmpty &&
          _subscriptions.any((sub) => sub.id == entry.key),
    )) {
      _subscriptionAutoRefreshTimer?.cancel();
      if (_legacyExclusionBinding == null) {
        _legacyExclusionBinding = _bindLegacyProxyExclusions();
        unawaited(
          _legacyExclusionBinding!.then(
            (_) {
              _legacyExclusionBinding = null;
              if (mounted) {
                _startSubscriptionAutoRefresh(syncBackground: syncBackground);
              }
            },
            onError: (Object error, StackTrace stack) {
              _legacyExclusionBinding = null;
              AppLogStore.error(
                'proxy exclusions',
                'Legacy migration failed: $error\n$stack',
              );
            },
          ),
        );
      }
      return;
    }
    if (syncBackground && Platform.isAndroid) {
      unawaited(_syncBackgroundSubscriptionUpdates());
    }
    if (_autoRefreshInFlight ||
        _backgroundSubscriptionSyncInFlight ||
        _subscriptions.isEmpty) {
      _subscriptionAutoRefreshTimer?.cancel();
      return;
    }
    final scheduledDelay = _subscriptionCoordinator.nextAutoRefreshDelay(
      _subscriptions,
      refreshOverdueNow: _refreshOverdueOnEntryPending,
    );
    final delay =
        scheduledDelay == Duration.zero && _activeProfileRefreshInFlight
        ? const Duration(seconds: 1)
        : scheduledDelay;
    if (delay == null) {
      _subscriptionAutoRefreshTimer?.cancel();
      return;
    }
    final deadline = DateTime.now().add(delay);
    final previousDeadline = _subscriptionAutoRefreshDeadline;
    if (_subscriptionAutoRefreshTimer?.isActive == true &&
        previousDeadline != null &&
        !deadline.isBefore(previousDeadline)) {
      return;
    }
    _subscriptionAutoRefreshTimer?.cancel();
    _subscriptionAutoRefreshDeadline = deadline;
    _subscriptionAutoRefreshTimer = Timer(delay, () {
      _subscriptionAutoRefreshTimer = null;
      _subscriptionAutoRefreshDeadline = null;
      if (!mounted) {
        return;
      }
      unawaited(_runSubscriptionAutoRefresh());
    });
  }

  Future<void> _runSubscriptionAutoRefresh() async {
    if (_autoRefreshInFlight || _backgroundSubscriptionSyncInFlight) {
      _startSubscriptionAutoRefresh();
      return;
    }
    if (!_ready ||
        _subscriptions.isEmpty ||
        !_foregroundLifecycleActive ||
        _splitRoutingResetSession.pending ||
        _activeProfileRefreshInFlight) {
      _startSubscriptionAutoRefresh();
      return;
    }
    _refreshOverdueOnEntryPending = false;
    _autoRefreshInFlight = true;
    try {
      final activeBefore = _activeSubscription;
      final result = await _subscriptionCoordinator.refreshDue(
        subscriptions: _subscriptions,
        activeSubscription: activeBefore,
        concurrency: 2,
        compareActiveRuntime: false,
      );
      if (!mounted || result.dueCount == 0) {
        return;
      }
      if (Platform.isAndroid) {
        await SubscriptionRefreshReports.save(result.entries);
        // Keep the persisted job up to date even if applying the refreshed
        // active config must wait for the UI or the current VPN operation.
        await _configureBackgroundSubscriptionRefresh();
        if (mounted) await _showSubscriptionRefreshReport();
      }
      if (!mounted) return;
      if (await _reloadRefreshedMetadataOnly(expectedId: _activeProfileId)) {
        return;
      }
      if (!await _waitForAutomaticSubscriptionApply()) return;
      // The user may have changed profiles or selection while downloading.
      // Do not restore the profile captured at the start of the request.
      final activeNow = _activeSubscription;
      final activeMetadata = activeNow == null
          ? null
          : SubscriptionStore.getMetadata(activeNow.id);
      final refreshedActiveSubscription =
          activeMetadata != null &&
              (activeMetadata.payloadRevision.isEmpty ||
                  activeMetadata.payloadRevision != activeNow?.payloadRevision)
          ? await SubscriptionStore.getInBackground(activeMetadata.id)
          : null;
      if (!mounted) return;
      final activeRuntimeChanged =
          activeNow != null &&
          refreshedActiveSubscription != null &&
          activeNow.id == _activeProfileId &&
          await SubscriptionRuntimeController.runtimeChangedInBackground(
            activeNow.copyWith(selectedProxyTag: _selectedProxyTag),
            refreshedActiveSubscription.copyWith(
              selectedProxyTag: _selectedProxyTag,
            ),
          );
      if (!mounted) return;
      await _reloadSubscriptions(
        expectedActiveProfileId: activeNow?.id,
        preferredSubscriptionId: refreshedActiveSubscription?.id,
        preferredProxyTag: refreshedActiveSubscription == null
            ? null
            : _validSelectedProxyTagForSubscription(
                refreshedActiveSubscription,
                _selectedProxyTag,
              ),
        applyRuntime: activeRuntimeChanged,
        resetRuntimeState: activeRuntimeChanged,
        restartRuntimeOnApply: _connected && activeRuntimeChanged,
        urlTestAfterApply: _connected && activeRuntimeChanged,
        automatic: true,
      );
      AppLogStore.info('subscription refresh', 'auto-refresh done');
    } catch (error) {
      AppLogStore.warning(
        'subscription refresh',
        'Auto-refresh failed: $error',
      );
    } finally {
      _autoRefreshInFlight = false;
      if (_backgroundSubscriptionSyncQueued && mounted) {
        _backgroundSubscriptionSyncQueued = false;
        unawaited(_syncBackgroundSubscriptionUpdates());
      } else {
        _startSubscriptionAutoRefresh();
      }
    }
  }

  Future<void> _syncBackgroundSubscriptionUpdates() async {
    if (!Platform.isAndroid || !_foregroundLifecycleActive) {
      return;
    }
    if (_backgroundSubscriptionSyncInFlight || _autoRefreshInFlight) {
      _backgroundSubscriptionSyncQueued = true;
      return;
    }
    _backgroundSubscriptionSyncInFlight = true;
    try {
      final entries = await SubscriptionBackgroundUpdates.applyPending();
      final backoff = await SubscriptionRefreshReports.backoffUntil();
      if (!mounted) return;
      ref
          .read(subscriptionRuntimeControllerProvider)
          .restoreAutoRefreshBackoff(backoff);
      if (entries.any((e) => e.succeeded)) {
        _backgroundSubscriptionReloadPending = true;
      }
      await _configureBackgroundSubscriptionRefresh();
      if (!mounted) return;
      if (_backgroundSubscriptionReloadPending &&
          await _reloadRefreshedMetadataOnly(expectedId: _activeProfileId)) {
        _backgroundSubscriptionReloadPending = false;
      }
      if (_backgroundSubscriptionReloadPending && _foregroundLifecycleActive) {
        if (!await _waitForAutomaticSubscriptionApply()) return;
        final activeBefore = _activeSubscription;
        final activeAfter = activeBefore != null
            ? await SubscriptionStore.getInBackground(activeBefore.id)
            : null;
        if (!await _waitForAutomaticSubscriptionApply()) return;
        final activeChanged =
            activeBefore != null &&
            activeAfter != null &&
            activeBefore.id == _activeSubscription?.id &&
            (activeBefore.outbounds.isNotEmpty ||
                activeBefore.payloadRevision.isEmpty ||
                activeBefore.payloadRevision != activeAfter.payloadRevision) &&
            await SubscriptionRuntimeController.runtimeChangedInBackground(
              activeBefore.copyWith(selectedProxyTag: _selectedProxyTag),
              activeAfter.copyWith(selectedProxyTag: _selectedProxyTag),
            );
        if (!mounted) return;
        await _reloadSubscriptions(
          expectedActiveProfileId: activeBefore?.id,
          applyRuntime: activeChanged,
          resetRuntimeState: activeChanged,
          restartRuntimeOnApply: _connected && activeChanged,
          urlTestAfterApply: false,
          automatic: true,
        );
        _backgroundSubscriptionReloadPending = false;
      }
      if (!mounted) return;
      await _showSubscriptionRefreshReport();
    } catch (error) {
      AppLogStore.warning(
        'subscription refresh',
        'Background synchronization failed: $error',
      );
    } finally {
      _backgroundSubscriptionSyncInFlight = false;
      if (_backgroundSubscriptionSyncQueued && mounted) {
        _backgroundSubscriptionSyncQueued = false;
        unawaited(_syncBackgroundSubscriptionUpdates());
      } else if (mounted) {
        _startSubscriptionAutoRefresh();
      }
    }
  }

  Future<void> _configureBackgroundSubscriptionRefresh() async {
    try {
      await SubscriptionBackgroundUpdates.configure(
        await SubscriptionStore.getAllMetadataInBackground(),
      );
    } catch (error) {
      AppLogStore.warning(
        'subscription refresh',
        'Cannot schedule the next background update: $error',
      );
    }
  }

  Future<void> _showSubscriptionRefreshReport() async {
    if (!mounted ||
        !_foregroundLifecycleActive ||
        !await SubscriptionRefreshReports.unread()) {
      return;
    }
    final entries = await SubscriptionRefreshReports.latest();
    final context = _navigatorKey.currentContext;
    if (!mounted ||
        !_foregroundLifecycleActive ||
        context == null ||
        !context.mounted ||
        entries.isEmpty) {
      return;
    }
    final l10n = AppLocalizations.of(context);
    final success = entries.where((e) => e.succeeded).length;
    _showAppSnackBar(
      l10n.subscriptionReportSummary(success, entries.length - success),
      actionLabel: l10n.subscriptionReportDetails,
      onAction: () {
        _navigatorKey.currentState?.push(
          MaterialPageRoute<void>(
            builder: (_) => const SubscriptionRefreshReportPage(),
          ),
        );
      },
    );
    await SubscriptionRefreshReports.markRead();
  }

  String _outboundDebugSnapshot({required String reason}) {
    final subscription = _activeSubscription;
    if (subscription == null) {
      return 'outbound snapshot reason=$reason activeSubscription=null';
    }
    final outbounds = subscription.outbounds;
    final sample = outbounds
        .take(14)
        .map((outbound) {
          final type = outbound.type;
          final deleted = outbound.info.deleted ? ' deleted' : '';
          final groupOnly = outbound.config['_group_only'] == true
              ? ' groupOnly'
              : '';
          final detour = outbound.config['detour']?.toString().trim() ?? '';
          final detourText = detour.isEmpty ? '' : ' detour=$detour';
          return '${outbound.tag}($type$deleted$groupOnly$detourText)';
        })
        .join(', ');
    return 'outbound snapshot reason=$reason '
        'sub=${subscription.id} selected=$_selectedProxyTag '
        'outbounds=${outbounds.length} groups=${subscription.groups.length} '
        'chains=${subscription.proxyChains.length}'
        '${sample.isEmpty ? '' : '\nsample: $sample'}';
  }

  void _logLibboxCall(String method, String detail) {
    AppLogStore.info(
      'libbox call',
      '$method $detail\n${_outboundDebugSnapshot(reason: method)}',
    );
  }

  void _completeOnboarding() {
    setState(() {
      _onboardingCompleted = true;
    });
    _saveStateSoon();
    if (_deepLinkImportCoordinator.hasPendingImport && _legalAccepted) {
      unawaited(_deepLinkImportCoordinator.drainPendingImports());
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_maybeShowHwidDefaultNotice());
      }
    });
  }

  void _acceptLegalDocuments() {
    setState(() {
      _acceptedLegalVersion = _requiredLegalVersion;
      _acceptedLegalAtMillis = DateTime.now().millisecondsSinceEpoch;
    });
    _saveStateSoon();
    if (_deepLinkImportCoordinator.hasPendingImport) {
      unawaited(_deepLinkImportCoordinator.drainPendingImports());
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_maybeShowHwidDefaultNotice());
      }
    });
  }

  void _resetOnboarding() {
    setState(() {
      _onboardingCompleted = false;
    });
    _saveStateSoon();
  }

  Future<void> _toggleConnection({String source = 'unknown'}) async {
    _haptic();
    if (_connectionPhase == AppConnectionPhase.stopping) {
      _runtimeIntent.queueStartAfterStop();
      AppLogStore.info(
        'runtime',
        'connection start queued while stopping source=$source',
      );
      return;
    }
    if (_connectionPhase == AppConnectionPhase.connected) {
      await _stopRuntime(reason: 'toggle_connection');
      return;
    }
    final runtimeStateKnown = await _syncRuntimeState();
    if (!mounted || (!runtimeStateKnown && !_connected && !_starting)) return;
    if (_runtimeActiveOrRequested) {
      await _stopRuntime(reason: 'toggle_connection');
      return;
    }

    await _startConnection(source: source);
  }

  bool get _runtimeActiveOrRequested =>
      _connected ||
      _runtimeDesiredByUser ||
      _connectionPhase == AppConnectionPhase.preparing ||
      _connectionPhase == AppConnectionPhase.configuring ||
      _connectionPhase == AppConnectionPhase.starting ||
      _connectionPhase == AppConnectionPhase.stopping ||
      _connectionPhase == AppConnectionPhase.recovering ||
      _connectionPhase == AppConnectionPhase.reconfiguring;

  Future<bool> _stopRuntime({
    required String reason,
    bool allowQueuedRestart = true,
  }) {
    return _runtimeSession.stop(
      activeOrRequested: _runtimeActiveOrRequested,
      allowQueuedRestart: allowQueuedRestart,
      suppressQueuedRestart: _runtimeIntent.suppressQueuedRestart,
      clearQueuedRestartSuppression:
          _runtimeIntent.clearQueuedRestartSuppression,
      performStop: () => _performRuntimeStop(reason: reason),
    );
  }

  Future<bool> _performRuntimeStop({required String reason}) async {
    _cancelAutomaticRuntimeRecovery('stop:$reason');
    _cancelManualRuntimeStart('stop:$reason');
    _runtimeIntent.beginExplicitStop();
    _groupUrlTestScheduler.cancel();
    _activeProxyIpController.cancelPending();
    _networkRecovery.cancelDecision();
    if (mounted) {
      setState(() {
        _setConnectionPhase(AppConnectionPhase.stopping);
      });
    } else {
      _setConnectionPhase(AppConnectionPhase.stopping);
    }
    await _latencyCoordinator.cancelAndWait(
      maxWait: const Duration(seconds: 2),
    );

    final stopped = await _runtimeLifecycle.stopRuntime(reason: reason);
    if (!mounted) {
      return stopped;
    }
    if (!stopped) {
      _runtimeIntent.restoreAfterStopFailure();
      setState(() {
        _setConnectionPhase(AppConnectionPhase.connected);
      });
      _showAppSnackBar(_vpnStopFailedMessage);
      return false;
    }

    final startAfterStop = _runtimeIntent.completeSuccessfulStop();
    setState(() {
      _setConnectionPhase(AppConnectionPhase.idle);
      _offlineUrlTestSession?.cancel();
      _offlineUrlTestSession = null;
      _offlineProbeConfig = null;
      _resetActiveProxyIpState();
      _proxyLocationCoordinator.reset();
      _runtimeRecovery.clearExcludedOutbounds();
      _clearLastStartedBuildCache();
      _runtimeRecovery.cancelRetry();
      _lowestLatency = null;
      _runtimeLowestOutboundTag = null;
      _runtimeLowestSelections.clear();
      _runtimeLatencies.clear();
      _unavailableLatencyTags.clear();
      _invalidatedLatencyTags.clear();
      _latencyErrors.clear();
      _latencyFailureCounts.clear();
      _applyRuntimeStateToDerivedCaches();
    });
    _urlTestCancelled = false;
    _updateUrlTestProgress(isRunning: false, isCancelled: false);
    unawaited(_syncQuickSettingsTileLabel());
    final deletedProfileId = _deferredProfileDeletionReload.takeAfterStop(
      stopped: true,
    );
    if (deletedProfileId != null && mounted) {
      await _reloadSubscriptions(
        preferredSubscriptionId: deletedProfileId,
        applyRuntime: false,
        resetRuntimeState: true,
      );
    } else {
      await _reloadDeferredSubscriptionAfterStop();
    }
    if (startAfterStop && mounted) {
      AppLogStore.info(
        'runtime',
        'connection queued start after stop source=$reason',
      );
      await _startConnection(source: 'queued_after_stop:$reason');
    }
    return true;
  }

  Future<void> _reloadDeferredSubscriptionAfterStop() async {
    if (!mounted ||
        _connected ||
        _runtimeIntent.explicitStopInProgress ||
        _subscriptionReloadDeferredUntilDisconnect != _activeProfileId) {
      return;
    }
    try {
      await _ensureActiveSubscriptionHydratedForRuntime();
    } catch (error) {
      AppLogStore.warning(
        'subscription refresh',
        'Deferred reload failed: $error',
      );
    }
  }

  Future<void> _startConnection({required String source}) async {
    final startupCore = _startupCoreReady;
    if (startupCore != null) {
      await startupCore;
      if (!mounted) return;
    }
    if (_splitRoutingResetSession.pending) {
      await _handleSplitRoutingReset();
      return;
    }
    if (_runtimeTransitionInProgress ||
        _starting ||
        _invalidOutboundRetryScheduled) {
      return;
    }
    // A foreground VPN can outlive Flutter. Reconcile with the native owner
    // before showing "Building config" or rebuilding an already running
    // runtime after the Activity has been recreated.
    final runtimeStateKnown = await _syncRuntimeState();
    if (!mounted || !runtimeStateKnown || _runtimeActiveOrRequested) {
      if (_connected) {
        AppLogStore.info(
          'runtime',
          'manual start reattached to existing runtime source=$source',
        );
      }
      return;
    }
    final startGeneration = _runtimeIntent.beginManualStart();
    final expectedExternalStopRevision = _runtimeIntent.externalStopRevision;
    _manualStartStateRevision = _lastNativeRuntimeStateRevision;
    AppLogStore.info(
      'sing-box',
      'manual start requested source=$source\n'
          '${_outboundDebugSnapshot(reason: 'manual start')}',
    );
    _trimRuntimeStartMemory('before_runtime_start');

    if (!Platform.isWindows && !_vpnInboundEnabled && !_proxyInboundEnabled) {
      _showAppSnackBar(
        _currentLocalizations?.inboundNoneEnabled ?? _vpnStartFailedMessage,
      );
      return;
    }

    if (!Platform.isWindows &&
        _vpnInboundEnabled &&
        _splitRoutingMode != SplitRoutingMode.disabled &&
        normalizeSplitRoutingPackages(_splitRoutingPackages).isEmpty) {
      _showAppSnackBar(
        _currentLocalizations?.splitRoutingEmptyWhitelist ??
            _vpnStartFailedMessage,
      );
      return;
    }

    SingboxConfigBuildResult? build;
    _runtimeIntent.markRuntimeDesired();
    _offlineUrlTestRequests.cancelPending();
    try {
      setState(() {
        _setConnectionPhase(AppConnectionPhase.preparing);
      });

      if (!await _ensureActiveSubscriptionHydratedForRuntime() ||
          !_manualRuntimeStartCurrent(startGeneration)) {
        if (_manualRuntimeStartCurrent(startGeneration)) {
          _runtimeIntent.clearRuntimeDesired();
          setState(() => _setConnectionPhase(AppConnectionPhase.idle));
        }
        return;
      }
      final selectedProfile = _activeSubscription;
      final startupSelection = _selectedProxyTag.trim().isEmpty
          ? selectedProfile?.selectedProxyTag ?? ''
          : _selectedProxyTag;
      var pickedProviderMember = false;
      if (selectedProfile != null &&
          _providerCompatibilityError(selectedProfile, startupSelection) !=
              null) {
        final member = await _chooseManualProviderMember(
          selectedProfile,
          startupSelection,
        );
        if (!_manualRuntimeStartCurrent(startGeneration)) return;
        if (member == null) {
          _runtimeIntent.clearRuntimeDesired();
          setState(() => _setConnectionPhase(AppConnectionPhase.idle));
          return;
        }
        _selectProxy(member, prepareConfigSnapshot: false);
        if (_selectedProxyTag != member) {
          _runtimeIntent.clearRuntimeDesired();
          setState(() => _setConnectionPhase(AppConnectionPhase.idle));
          return;
        }
        pickedProviderMember = true;
      }

      final granted = await _singboxRuntime.prepareVpn(
        requiresVpn: Platform.isWindows
            ? _settings.windowsModes.tunEnabled
            : _vpnInboundEnabled,
      );
      if (!_manualRuntimeStartCurrent(startGeneration)) {
        return;
      }
      if (!granted) {
        _runtimeIntent.clearRuntimeDesired();
        setState(() {
          _setConnectionPhase(AppConnectionPhase.idle);
        });
        return;
      }

      while (true) {
        await _synchronizeSelectedProxyBeforeStart();
        if (!_manualRuntimeStartCurrent(startGeneration)) {
          return;
        }
        setState(() => _setConnectionPhase(AppConnectionPhase.configuring));

        build = await _configCoordinator.buildCurrentSingboxConfigInBackground(
          returnConfig: true,
          // Native service startup validates the staged config. Avoid parsing
          // it twice on manual start; reloads still preflight replacements.
          validateConfig: false,
        );
        if (!_manualRuntimeStartCurrent(startGeneration)) {
          if (build != null) {
            _configCoordinator.discardPreparedConfigCandidate(build);
          }
          return;
        }
        if (build == null) {
          _runtimeIntent.clearRuntimeDesired();
          setState(() => _setConnectionPhase(AppConnectionPhase.idle));
          return;
        }
        final activeProfile = _activeSubscription;
        if (build.selectorDefaultTag != xrayProfileRejectTag &&
            (activeProfile == null ||
                _providerCompatibilityError(activeProfile, _selectedProxyTag) ==
                    null)) {
          break;
        }
        _configCoordinator.discardPreparedConfigCandidate(build);
        build = null;

        if (pickedProviderMember || activeProfile == null) {
          _runtimeIntent.clearRuntimeDesired();
          setState(() => _setConnectionPhase(AppConnectionPhase.failed));
          _showAppSnackBar(_vpnStartFailedMessage);
          return;
        }
        final member = await _chooseManualProviderMember(
          activeProfile,
          _selectedProxyTag,
        );
        if (!_manualRuntimeStartCurrent(startGeneration)) return;
        if (member != null) {
          _selectProxy(member, prepareConfigSnapshot: false);
          if (_selectedProxyTag == member) {
            pickedProviderMember = true;
            continue;
          }
        }
        _runtimeIntent.clearRuntimeDesired();
        setState(() => _setConnectionPhase(AppConnectionPhase.idle));
        return;
      }
      if (!_applyStartupValidationResult(build, 'manual start')) {
        _configCoordinator.discardPreparedConfigCandidate(build);
        _runtimeIntent.clearRuntimeDesired();
        setState(() {
          _setConnectionPhase(AppConnectionPhase.failed);
        });
        _showNoValidOutboundsWarning();
        return;
      }
      final logicalSession = _offlineUrlTestSession;
      if (logicalSession != null &&
          !logicalSession.isTerminal &&
          _offlineProbeRunning) {
        final currentFingerprint = probeFingerprintForConfig(build.plan.config);
        if (currentFingerprint != logicalSession.fingerprint) {
          logicalSession.fail('probe_config_changed');
          _latencyCoordinator.cancel();
          _publishOfflineUrlTestProgress();
          await _stopOfflineProbe();
        } else {
          logicalSession.pauseForVpn();
          _publishOfflineUrlTestProgress();
          await _latencyCoordinator.cancelAndWait();
          try {
            await _stopOfflineProbe(retainConfig: true);
          } catch (error) {
            logicalSession.runOffline();
            _publishOfflineUrlTestProgress();
            unawaited(
              _runLogicalUrlTest(logicalSession, logicalSession.pendingTags),
            );
            _configCoordinator.discardPreparedConfigCandidate(build);
            _runtimeIntent.clearRuntimeDesired();
            setState(() => _setConnectionPhase(AppConnectionPhase.idle));
            _showAppSnackBar('Не удалось остановить проверку: $error');
            return;
          }
        }
      }
      setState(() {
        _setConnectionPhase(AppConnectionPhase.starting);
      });
      var selectedTagForStart = _selectedProxyTag.trim();
      if (_userExcludedTags.contains(selectedTagForStart)) {
        // The builder has selected an eligible default. Do not immediately
        // reassert the previous, now-excluded manual choice over that default.
        final rootSelector = (build.plan.config['outbounds'] as List)
            .whereType<Map<String, dynamic>>()
            .firstWhere((outbound) => outbound['tag'] == 'select');
        selectedTagForStart = rootSelector['default'] as String;
        setState(() => _selectedProxyTag = selectedTagForStart);
        _saveStateSoon();
      }
      if (selectedTagForStart.isNotEmpty) {
        _proxySelection.guardCurrentSelectionForRuntime(
          tag: selectedTagForStart,
          previousTag: selectedTagForStart,
          onTimeout: _handleRuntimeProxySelectionTimeout,
          confirmationTimeout:
              _runtimeLifecycle.startTimeout +
              _runtimeCommands.selectionTimeout +
              const Duration(seconds: 2),
        );
      }
      await _startRuntimeWithBuild(
        build,
        useVpn: _vpnInboundEnabled,
        manualStartGeneration: startGeneration,
        expectedExternalStopRevision: expectedExternalStopRevision,
      );
      if (logicalSession != null &&
          logicalSession.phase == OfflineUrlTestPhase.pausingForVpn) {
        unawaited(_resumeLogicalUrlTestAfterVpnStart(logicalSession));
      }
    } catch (error, stackTrace) {
      if (build != null) {
        _configCoordinator.discardPreparedConfigCandidate(build);
      }
      if (!_manualRuntimeStartCurrent(startGeneration)) {
        AppLogStore.info(
          'runtime',
          'discarded cancelled manual start result source=$source error=$error',
        );
        return;
      }
      AppLogStore.error(
        'sing-box',
        'manual start failed source=$source error=$error\n$stackTrace',
      );
      await _handleRuntimeError(error.toString(), false);
    }
  }

  Future<void> _resumeLogicalUrlTestAfterVpnStart(
    OfflineUrlTestSession session,
  ) async {
    for (var attempt = 0; attempt < 150; attempt++) {
      if (!mounted || _offlineUrlTestSession != session || session.isTerminal) {
        return;
      }
      final status = await _singboxRuntime.status();
      if (status['running'] == true &&
          runtimeModeMatches(status['mode']?.toString(), useVpn: true) &&
          _connected &&
          await _runtimeOperations.refreshUrlTestReadiness(
            () => _networkInterfaceUsable(reason: 'offline_handoff_ready'),
          )) {
        session.resumeOnVpn();
        _offlineProbeConfig = null;
        _publishOfflineUrlTestProgress();
        await _runLogicalUrlTest(session, session.pendingTags);
        return;
      }
      if (status['running'] == false &&
          _connectionPhase == AppConnectionPhase.failed) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (_offlineUrlTestSession != session || session.isTerminal) return;
    final status = await _singboxRuntime.status();
    final probe = _offlineProbeConfig;
    if (status['running'] != true && probe != null && mounted) {
      try {
        _runtimeIntent.clearRuntimeDesired();
        await _singboxRuntime.startProbe(probe.build.configJson);
        _offlineProbeRunning = true;
        if (await _awaitRuntimeMode('probe', _offlineStartGeneration)) {
          session.runOffline();
          _publishOfflineUrlTestProgress();
          await _runLogicalUrlTest(session, session.pendingTags);
          return;
        }
      } catch (error) {
        AppLogStore.warning('latency', 'probe restore failed: $error');
      }
      if (_offlineProbeRunning) {
        try {
          await _stopOfflineProbe();
        } catch (error) {
          AppLogStore.warning(
            'latency',
            'probe restore cleanup failed: $error',
          );
        }
      }
    }
    session.fail('vpn_handoff_failed');
    _publishOfflineUrlTestProgress();
  }

  bool _manualRuntimeStartCurrent(int generation) {
    return mounted && _runtimeIntent.isManualStartCurrent(generation);
  }

  void _cancelManualRuntimeStart(String reason) {
    _runtimeIntent.invalidateManualStart();
    _configCoordinator.cancelPendingWork(reason: reason);
  }

  String? _providerCompatibilityError(Subscription subscription, String tag) =>
      SingboxConfigBuilder.xrayProfileCompatibilityError(
        subscription,
        tag,
        _latencyCoordinator.capabilities,
      );

  bool _providerMemberPickerOpen = false;

  Future<String?> _chooseManualProviderMember(
    Subscription subscription,
    String tag,
  ) async {
    final context = _navigatorKey.currentContext;
    final l10n = _currentLocalizations;
    if (context == null || l10n == null || _providerMemberPickerOpen) {
      return null;
    }
    final profile = providerProfileForSelection(subscription.groups, tag);
    AppLogStore.warning(
      AppLogStore.profileCompatibility,
      'Provider profile selection unavailable: '
      '${_providerCompatibilityError(subscription, tag) ?? 'no usable proxy route'} '
      'parser=${subscription.providerProfileParserVersion} '
      'members=${profile?.outboundTags.length ?? 0} '
      'profiles=${_latencyCoordinator.capabilities.supportsProviderProfiles} '
      'costs=${_latencyCoordinator.capabilities.supportsProviderBalancerCosts}',
    );
    if (profile == null) {
      _showAppSnackBar(l10n.subscriptionProviderProfileUnsupported);
      return null;
    }
    final tags = profile.outboundTags.toSet();
    final excluded = _userExcludedTags;
    final members = subscription.outbounds
        .where((outbound) {
          return tags.contains(outbound.tag) &&
              isConcreteSubscriptionServer(outbound) &&
              !excluded.contains(outbound.tag);
        })
        .toList(growable: false);
    if (members.isEmpty) {
      _showAppSnackBar(l10n.subscriptionProviderProfileUnsupported);
      return null;
    }
    final generation = _proxySelection.generation;
    final revision = subscription.payloadRevision;
    _providerMemberPickerOpen = true;
    try {
      final member = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(profile.name),
          content: SizedBox(
            width: 360,
            height: 320,
            child: ListView.builder(
              itemCount: members.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(l10n.subscriptionProviderManualNodeHint),
                  );
                }
                final server = members[index - 1];
                final summary = _displaySummaryForOutbound(server);
                return ListTile(
                  title: Text(summary.displayName),
                  subtitle: Text(
                    _hideServerIp ? summary.protocolLabel : summary.detailText,
                  ),
                  trailing: ManualServerPing(
                    name: summary.displayName,
                    state: _proxyRuntimeVisualStates.listenableFor(server.tag),
                    fallback: _runtimeVisualStateFor(summary),
                    onTest: _runtimeTransitionInProgress
                        ? null
                        : () {
                            if (mounted &&
                                subscription.id == _activeSubscription?.id &&
                                revision ==
                                    _activeSubscription?.payloadRevision &&
                                _proxySelection.isCurrentGeneration(
                                  generation,
                                )) {
                              unawaited(_runProxyUrlTest(server.tag));
                            }
                          },
                  ),
                  onTap: () => Navigator.pop(context, server.tag),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.cancel),
            ),
          ],
        ),
      );
      return member != null &&
              mounted &&
              subscription.id == _activeSubscription?.id &&
              revision == _activeSubscription?.payloadRevision &&
              _proxySelection.isCurrentGeneration(generation) &&
              !_userExcludedTags.contains(member)
          ? member
          : null;
    } finally {
      _providerMemberPickerOpen = false;
    }
  }

  void _selectProxy(String tag, {bool prepareConfigSnapshot = true}) {
    if (_userExcludedTags.contains(tag)) return;
    final activeSubscription = _activeSubscription;
    if (activeSubscription == null ||
        _proxySelection.pendingRuntimeSelectTag == tag) {
      return;
    }
    if (_providerCompatibilityError(activeSubscription, tag) != null) {
      unawaited(() async {
        final member = await _chooseManualProviderMember(
          activeSubscription,
          tag,
        );
        if (member != null) _selectProxy(member);
      }());
      return;
    }
    if (!Platform.isAndroid &&
        _selectedProxyTag == tag &&
        !_proxySelection.hasPendingRuntimeSelection &&
        !_proxySelection.runtimeSelectionUnconfirmed) {
      return;
    }

    final previousTag = _selectedProxyTag;
    final previousPendingTag = _proxySelection.pendingRuntimeSelectTag;
    AppLogStore.info(
      'proxy',
      'user requested new outbound '
          'from=${previousTag.isEmpty ? '<none>' : previousTag}'
          ' to=$tag '
          'subscription=${activeSubscription.id} '
          'connected=$_connected',
    );
    _haptic();
    _runtimeOperations.beginSelection(tag);
    final selectInRuntime = _proxySelection.runtimeSelectionUpdatesAllowed(
      connected: _connected,
      connectionStable: _connectionPhase == AppConnectionPhase.connected,
      transitionInProgress: _runtimeTransitionInProgress,
    );
    final selectionGeneration = selectInRuntime
        ? _beginRuntimeProxySelectionGuard(tag, previousTag)
        : _beginLocalProxySelection();
    final requireRuntimeConfirmation = selectInRuntime && Platform.isAndroid;
    if (requireRuntimeConfirmation) {
      _activeProxyIpController.cancelPending();
    }
    if (Platform.isAndroid &&
        !_runtimeActiveOrRequested &&
        !_runtimeIntent.explicitStopInProgress) {
      unawaited(
        NetworkServerSettings.rememberOffline(
          activeSubscription.id,
          tag,
        ).catchError((Object error) {
          AppLogStore.warning('proxy', 'Cannot remember server: $error');
        }),
      );
    }
    if (!requireRuntimeConfirmation) {
      final updatedSubscription = _withSelectedOutbound(
        activeSubscription,
        tag,
      );
      setState(() {
        _subscriptions = _replaceSubscription(updatedSubscription);
        _selectedProxyTag = tag;
        _displayProxyCache =
            _displayProxyForSelectedTag(tag) ?? _displayProxyCache;
      });
      _resetActiveProxyIpState(rebuild: false);
      final logicalSession = _offlineUrlTestSession;
      if (_offlineProbeRunning &&
          logicalSession != null &&
          !logicalSession.isTerminal) {
        final target = _currentResolvedActiveOutboundTag();
        if (target != null && logicalSession.pendingTags.contains(target)) {
          unawaited(
            _latencyCoordinator.runTarget(
              targetOutboundTag: target,
              reason: 'offline_selection_priority',
              force: false,
            ),
          );
        }
      }
      _scheduleVpnNotificationSync();
      unawaited(_syncQuickSettingsTileLabel());
      unawaited(
        _proxySelection.enqueuePersistence(
          generation: selectionGeneration,
          action: () => _persistSelectedProxySelection(
            updatedSubscription,
            generation: selectionGeneration,
            // The probe owns the current config file until the VPN handoff.
            // Persist selection metadata now; the VPN build below includes it.
            prepareConfigSnapshot:
                prepareConfigSnapshot &&
                !selectInRuntime &&
                !_offlineProbeRunning,
          ),
        ),
      );
    }
    _publishProxyRuntimeVisualStatesForTags({
      previousTag,
      tag,
      ?previousPendingTag,
    });
    if (selectInRuntime) {
      unawaited(() async {
        try {
          _logLibboxCall(
            'selectOutbound',
            'reason=user proxy select group=select outbound=$tag',
          );
          final result = await _runtimeCommands.selectOutbound(
            tag,
            command: Platform.isAndroid
                ? (_, outboundTag) => NetworkServerSettings.selectManual(
                    activeSubscription.id,
                    outboundTag,
                  )
                : null,
          );
          if (!mounted ||
              !_proxySelection.isCurrentGeneration(selectionGeneration)) {
            return;
          }
          if (result.status == RuntimeSelectionStatus.stale) {
            if (requireRuntimeConfirmation) {
              await _reconcileRuntimeProxySelection(selectionGeneration);
            }
            return;
          }
          if (!result.applied) {
            throw result.error ?? StateError('selector command failed');
          }
          AppLogStore.info(
            'libbox call',
            'selectOutbound done group=select outbound=$tag '
                'elapsedMs=${result.elapsed.inMilliseconds}',
          );
          if (requireRuntimeConfirmation) {
            await _reconcileRuntimeProxySelection(selectionGeneration);
          } else {
            await _persistSelectedProxyConfigSnapshot(
              reason: 'proxy selection persisted',
              generation: selectionGeneration,
            );
            _clearRuntimeProxySelectionGuard(generation: selectionGeneration);
            _scheduleActiveOutboundIpRefresh();
          }
          if (_connected && !_runtimeTransitionInProgress) {
            _scheduleGroupUrlTest(
              reason: 'selection',
              delay: const Duration(milliseconds: 1500),
            );
          }
        } catch (error) {
          if (!mounted ||
              !_proxySelection.isCurrentGeneration(selectionGeneration)) {
            return;
          }
          AppLogStore.error(
            'proxy',
            'Failed to select proxy "$tag" via command API: '
                '$error. Runtime restart was not requested.',
          );
          if (requireRuntimeConfirmation) {
            await _reconcileRuntimeProxySelection(selectionGeneration);
          } else {
            _clearRuntimeProxySelectionGuard(generation: selectionGeneration);
          }
          _showAppSnackBar('Failed to select proxy: $error');
        }
      }());
    }
  }

  Future<void> _persistSelectedProxySelection(
    Subscription updatedSubscription, {
    required int generation,
    required bool prepareConfigSnapshot,
  }) async {
    try {
      await Future.wait<void>([
        SubscriptionStore.saveSelectedProxyMetadata(updatedSubscription),
        _persistState(),
      ]);
      if (prepareConfigSnapshot) {
        await _persistSelectedProxyConfigSnapshot(
          reason: 'pre-start proxy selection persisted',
          generation: generation,
        );
      }
    } catch (error) {
      AppLogStore.error(
        'proxy',
        'Failed to persist selected outbound '
            'tag=${updatedSubscription.selectedProxyTag}: $error',
      );
    }
  }

  Future<void> _synchronizeSelectedProxyBeforeStart() async {
    await _proxySelection.waitForPersistence();
    if (!mounted) {
      return;
    }
    final activeSubscription = _activeSubscription;
    if (activeSubscription == null) {
      return;
    }
    var tag = _selectedProxyTag.trim();
    if (tag.isEmpty && activeSubscription.selectedProxyTag.trim().isNotEmpty) {
      tag = activeSubscription.selectedProxyTag.trim();
      if (mounted) {
        setState(() {
          _selectedProxyTag = tag;
          _displayProxyCache =
              _displayProxyForSelectedTag(tag) ?? _displayProxyCache;
          _applyRuntimeStateToDerivedCaches();
        });
      } else {
        _selectedProxyTag = tag;
      }
    }
    if (tag.isEmpty) {
      await _persistState();
      return;
    }
    if (activeSubscription.selectedProxyTag == tag) {
      await Future.wait<void>([
        SubscriptionStore.saveSelectedProxyMetadata(activeSubscription),
        _persistState(),
      ]);
      return;
    }
    final updatedSubscription = _withSelectedOutbound(activeSubscription, tag);
    if (mounted) {
      setState(() {
        _subscriptions = _replaceSubscription(updatedSubscription);
        _activeLookupSubscription = null;
        _applyRuntimeStateToDerivedCaches();
      });
    } else {
      _subscriptions = _replaceSubscription(updatedSubscription);
      _activeLookupSubscription = null;
    }
    AppLogStore.info(
      'proxy',
      'start selection sync active=${updatedSubscription.id} '
          'selected=$tag previous=${activeSubscription.selectedProxyTag}',
    );
    await Future.wait<void>([
      SubscriptionStore.saveSelectedProxyMetadata(updatedSubscription),
      _persistState(),
    ]);
  }

  Set<String> _expectedLatencyTagsForSession(String targetTag) {
    final normalizedTarget = targetTag.trim();
    if (normalizedTarget.isNotEmpty) {
      return <String>{normalizedTarget};
    }
    final runtimeTags = _runtimeRecovery.lastStartedUrlTestOutboundTags;
    return runtimeTags.isNotEmpty ? runtimeTags : _userVisibleServerTags();
  }

  Set<String> _userVisibleServerTags() {
    return _proxyServerCatalog
        .tagsFor(_activeSubscription)
        .difference(_userExcludedTags);
  }

  void _synchronizeUrlTestProgressCatalog() {
    final subscription = _activeSubscription;
    _urlTestProgressCounter.synchronizeCatalog(
      scopeKey: subscription?.id,
      catalogComplete:
          subscription == null ||
          subscription.outbounds.isNotEmpty ||
          (!subscription.hasRawPayload &&
              subscription.cachedVisibleProxyCount <= 0),
      // Only inspect membership when the source lists change; the counter
      // preserves an active sweep across ping/IP/country metadata changes.
      catalogKey: (
        subscription?.id,
        subscription?.outbounds,
        subscription?.groups,
        subscription?.proxyChains,
        _runtimeRecovery.lastStartedUrlTestOutboundTags,
      ),
      visibleTags: _userVisibleServerTags,
      testableTags: () => _runtimeRecovery.lastStartedUrlTestOutboundTags,
      resultForTag: _urlTestProgressResultForTag,
    );
  }

  void _updateUrlTestProgress({
    bool? isRunning,
    bool? isCancelled,
    bool resetCounter = true,
    bool publishVisualRevision = true,
  }) {
    _synchronizeUrlTestProgressCatalog();
    if (resetCounter) {
      final testableTags =
          _runtimeRecovery.lastStartedUrlTestOutboundTags.isNotEmpty
          ? _runtimeRecovery.lastStartedUrlTestOutboundTags
          : _userVisibleServerTags();
      if (isRunning == true) {
        _urlTestProgressCounter.beginSweep(testableTags: testableTags);
      } else {
        _urlTestProgressCounter.reset(
          visibleTags: _userVisibleServerTags(),
          testableTags: testableTags,
          resultForTag: _urlTestProgressResultForTag,
          includeKnownVisibleResults: true,
        );
      }
    }
    final nextState = _urlTestProgressCounter.state(
      isRunning:
          isRunning ??
          (_latencyCoordinator.isRunning &&
              _latencyCoordinator.kind == LatencySessionKind.full),
      isCancelled: isCancelled ?? _urlTestCancelled,
      showCheckProgress: _latencyCoordinator.isCurrentSessionUserSweep,
    );
    final logicalSession = _offlineUrlTestSession;
    if (logicalSession != null && (!logicalSession.isTerminal || !_connected)) {
      // Catalog hydration/metadata must not take publication ownership from
      // an offline sweep, including its completed or cancelled result.
      _publishOfflineUrlTestProgress();
    } else {
      _urlTestProgressNotifier.value = nextState;
    }
    if (isRunning == false && publishVisualRevision) {
      _proxyVisualRevisionDebounceTimer?.cancel();
      _proxyRuntimeVisualStates.notifyRevision();
      AppLogStore.info(
        'latency',
        'urltest_reconcile profile=${_activeSubscription?.id ?? "none"} '
            'expected=${nextState.total} completed=${nextState.completed ?? nextState.tested} '
            'testable=${nextState.testable} excluded=${nextState.skipped} pending=${nextState.pending} '
            'visibleSuccess=${nextState.working}',
      );
    }
  }

  bool? _urlTestProgressResultForTag(String tag) {
    if (_proxyRuntime.isLatencyInvalidated(tag) ||
        !_proxyRuntime.runtimeLatencyTimes.containsKey(tag)) {
      return null;
    }
    final latency = _proxyRuntime.runtimeLatencies[tag];
    if (latency != null && latency > 0) return true;
    if (_proxyRuntime.unavailableLatencyTags.contains(tag) ||
        _proxyRuntime.latencyErrors.containsKey(tag)) {
      return false;
    }
    return null;
  }

  bool _hasFreshUrlTestResult(String tag) => latencyResultIsFresh(
    result: _urlTestProgressResultForTag(tag),
    measuredAtSeconds: _proxyRuntime.runtimeLatencyTimes[tag],
    nowSeconds: DateTime.now().millisecondsSinceEpoch ~/ 1000,
    maxAgeSeconds: max(15, _urlTestIntervalSeconds),
    invalidated: _proxyRuntime.isLatencyInvalidated(tag),
  );

  void _updateUrlTestProgressForTags(
    Iterable<String> changedTags, {
    Set<String>? completedTags,
  }) {
    final logicalSession = _offlineUrlTestSession;
    if (logicalSession != null && (!logicalSession.isTerminal || !_connected)) {
      _publishOfflineUrlTestProgress();
      return;
    }
    if (logicalSession != null && _offlineProgressPublished) {
      _publishOfflineUrlTestProgress();
    }
    _synchronizeUrlTestProgressCatalog();
    _urlTestProgressCounter.update(
      changedTags,
      _urlTestProgressResultForTag,
      completedTags: completedTags,
    );
    _urlTestProgressNotifier.value = _urlTestProgressCounter.state(
      isRunning: _fullUrlTestSessionRunning,
      isCancelled: _urlTestCancelled,
      showCheckProgress: _latencyCoordinator.isCurrentSessionUserSweep,
    );
  }

  void _scheduleGroupUrlTest({
    required String reason,
    Duration delay = const Duration(milliseconds: 2500),
    int maxRunAttempts = 1,
  }) {
    if (_offlineUrlTestSession?.suppressesAutomaticCheck(
          reason: reason,
          physicalNetworkEpoch: _physicalNetworkEpoch,
        ) ==
        true) {
      AppLogStore.info(
        'latency',
        'automatic URLTest skipped after completed offline sweep reason=$reason',
      );
      if (reason == 'runtime_diagnostics_ready' && _autoCheckServers) {
        _schedulePeriodicGroupUrlTest();
      }
      return;
    }
    if (!mounted ||
        (_latencyCoordinator.isCurrentSessionManual && reason != 'selection') ||
        (_offlineUrlTestSession != null &&
            !_offlineUrlTestSession!.isTerminal) ||
        (!_autoCheckServers && reason == 'periodic')) {
      return;
    }
    if (!_foregroundLifecycleActive) {
      if (reason != 'periodic') _deferredAutomaticUrlTest.defer();
      return;
    }
    AutomaticUrlTestScope scope() => automaticUrlTestScope(
      reason: reason,
      autoCheckServers: _autoCheckServers,
      supportsTargeted:
          _latencyCoordinator.capabilities.supportsTargetedUrlTest,
      selectedTag: _concreteTagsForProxyGroup(_selectedProxyTag).isNotEmpty
          ? _selectedProxyTag
          : _currentResolvedActiveOutboundTag() ?? '',
    );
    final selectedScope = scope();
    AppLogStore.info(
      'latency',
      'URLTest policy reason=$reason '
          'autoCheckServers=$_autoCheckServers '
          'supportsTargeted=${_latencyCoordinator.capabilities.supportsTargetedUrlTest} '
          'scope=${selectedScope.name}',
    );
    AppLogStore.debug(
      'latency',
      'automatic URLTest scheduled reason=$reason '
          'delayMs=${delay.inMilliseconds}',
    );
    _groupUrlTestScheduler.schedule(
      reason: reason,
      delay: delay,
      canRun: () {
        if (!mounted ||
            _automaticSubscriptionApplyInFlight ||
            _manualUrlTestPreparing ||
            (_latencyCoordinator.isCurrentSessionManual &&
                reason != 'selection') ||
            _offlineUrlTestSession?.suppressesAutomaticCheck(
                  reason: reason,
                  physicalNetworkEpoch: _physicalNetworkEpoch,
                ) ==
                true ||
            (_offlineUrlTestSession != null &&
                !_offlineUrlTestSession!.isTerminal) ||
            !_connected ||
            !_foregroundLifecycleActive ||
            _runtimeTransitionInProgress ||
            !_runtimeOperations.diagnosticsReady) {
          return false;
        }
        final nextScope = scope();
        return switch (nextScope) {
          AutomaticUrlTestScope.none => false,
          AutomaticUrlTestScope.full =>
            !_urlTestInFlight && _latencyCoordinator.canStartSession,
          AutomaticUrlTestScope.selected =>
            (!_latencyCoordinator.isRunning &&
                    _latencyCoordinator.canStartSession) ||
                _latencyCoordinator.kind == LatencySessionKind.full,
        };
      },
      run: () {
        final nextScope = scope();
        AppLogStore.info(
          'latency',
          'automatic URLTest start reason=$reason scope=${nextScope.name}',
        );
        if (reason == 'runtime_diagnostics_ready') {
          return _runStartupGroupUrlTest(nextScope);
        }
        if (nextScope == AutomaticUrlTestScope.selected) {
          if (_concreteTagsForProxyGroup(_selectedProxyTag).isNotEmpty) {
            return _checkProxyGroup(
              _selectedProxyTag,
              force: false,
              reason: 'automatic_selected_group_$reason',
            );
          }
          final tag = _currentResolvedActiveOutboundTag()?.trim() ?? '';
          if (tag.isEmpty) return Future<bool>.value(false);
          if (_latencyCoordinator.kind == LatencySessionKind.full &&
              _urlTestProgressResultForTag(tag) != null) {
            return Future<bool>.value(true);
          }
          return _latencyCoordinator.runTarget(
            targetOutboundTag: tag,
            reason: 'automatic_selected_$reason',
            force: false,
          );
        }
        if (nextScope == AutomaticUrlTestScope.full) {
          return _latencyCoordinator.runFull(reason: reason, mode: 'manual');
        }
        return Future<bool>.value(false);
      },
      maxRunAttempts: maxRunAttempts,
      onSettled: (success) {
        if (!success) {
          AppLogStore.warning(
            'latency',
            'automatic group URLTest completed without available results '
                'reason=$reason attempts=$maxRunAttempts',
          );
        }
        if (_autoCheckServers &&
            mounted &&
            _connected &&
            _foregroundLifecycleActive) {
          _schedulePeriodicGroupUrlTest();
        }
      },
    );
  }

  void _schedulePeriodicGroupUrlTest() {
    if (!_autoCheckServers ||
        !_latencyCoordinator.capabilities.supportsUrlTestSessionStatus) {
      return;
    }
    _scheduleGroupUrlTest(
      reason: 'periodic',
      delay: _periodicUrlTestDeadline.remaining(
        now: DateTime.now(),
        interval: Duration(seconds: max(15, _urlTestIntervalSeconds)),
      ),
      maxRunAttempts: 1,
    );
  }

  Future<bool> _runStartupGroupUrlTest(
    AutomaticUrlTestScope scope, {
    bool selectionRetryAllowed = true,
  }) async {
    if (scope == AutomaticUrlTestScope.none) return Future.value(false);
    final runtimeGeneration = _runtimeOperations.nativeRuntimeGeneration;
    final operationGeneration = _runtimeOperations.urlTestGeneration;
    final networkGeneration = _networkInterfaceGeneration;
    final epoch = _physicalNetworkEpoch;
    final selection = _proxySelection.generation;
    final selectionEpoch = _startupUrlTestSelectionEpoch;
    final selectedProxyTag = _selectedProxyTag;
    final subscriptionId = _activeSubscription?.id;
    final revision = _activeSubscription?.payloadRevision;
    final selectedMembers = _concreteTagsForProxyGroup(_selectedProxyTag);
    final target = _currentResolvedActiveOutboundTag()?.trim() ?? '';
    final tags = scope == AutomaticUrlTestScope.full
        ? _expectedLatencyTagsForSession('').toList()
        : selectedMembers.isNotEmpty
        ? selectedMembers.toList()
        : [if (target.isNotEmpty) target];
    bool contextCurrent() =>
        mounted &&
        _connected &&
        _foregroundLifecycleActive &&
        !_runtimeTransitionInProgress &&
        _runtimeOperations.diagnosticsReady &&
        !_manualUrlTestPreparing &&
        !_latencyCoordinator.isCurrentSessionManual &&
        runtimeGeneration == _runtimeOperations.nativeRuntimeGeneration &&
        operationGeneration == _runtimeOperations.urlTestGeneration &&
        networkGeneration == _networkInterfaceGeneration &&
        epoch == _physicalNetworkEpoch &&
        _proxySelection.isCurrentGeneration(selection) &&
        subscriptionId == _activeSubscription?.id &&
        revision == _activeSubscription?.payloadRevision;
    bool current() =>
        contextCurrent() &&
        selectionEpoch == _startupUrlTestSelectionEpoch &&
        selectedProxyTag == _selectedProxyTag &&
        target == (_currentResolvedActiveOutboundTag()?.trim() ?? '');
    void replayBorrowed(
      Map<String, dynamic> reply, {
      bool reconcileSelection = false,
    }) {
      if (!current()) return;
      final borrowedTag = reply['borrowedTag']?.toString() ?? '';
      if (!tags.contains(borrowedTag) ||
          (reply['measuredAtMillis'] as num? ?? 0) <= 0 ||
          (reply['revision'] as num? ?? 0) <= 0 ||
          (reply['sessionId'] as num? ?? 0) <= 0) {
        return;
      }
      _applyRuntimeUrlTestResult(
        RuntimeUrlTestResult(
          tag: borrowedTag,
          measuredAtMillis: (reply['measuredAtMillis'] as num).toInt(),
          delay: (reply['delayMillis'] as num?)?.toInt() ?? 0,
          status: reply['status']?.toString() ?? '',
          error: reply['error']?.toString() ?? '',
          errorCode: reply['errorCode']?.toString() ?? '',
          revision: (reply['revision'] as num).toInt(),
          networkGeneration: (reply['networkGeneration'] as num).toInt(),
          sessionId: (reply['sessionId'] as num).toInt(),
        ),
        borrowedStartupResult: reconcileSelection,
      );
    }

    var selectionReconciled = false;
    final success = await runStartupUrlTestHandoff(
      runtimeGeneration: runtimeGeneration,
      networkGeneration: networkGeneration,
      coveredTags: tags,
      prepare: (coverage) => _singboxRuntime.prepareStartupUrlTest(
        runtimeGeneration: runtimeGeneration,
        coveredTags: coverage,
      ),
      isCurrent: current,
      acceptNativeSelection: (reply) {
        final rawSelections = reply['selectedOutbounds'];
        if (rawSelections is! Map || rawSelections.isEmpty) return true;
        final knownGroups = {
          'select',
          ...lowestProxyTags,
          ..._activeGroupByTagLookup.keys,
        };
        final nativeSelections = <String, String>{
          for (final entry in rawSelections.entries)
            if (knownGroups.contains(entry.key) && entry.value is String)
              entry.key as String: entry.value as String,
        };
        final localSelections = {
          ..._runtimeGroupSelections,
          ..._runtimeLowestSelections,
          'select': _selectedProxyTag,
        };
        if (nativeSelections.entries.every(
          (entry) => localSelections[entry.key] == entry.value,
        )) {
          return true;
        }
        if (!current()) return false;
        // A fresh native result must replace an old unavailable marker BEFORE
        // applying lowest's choice, otherwise that choice gets pruned by the
        // previous telemetry. Ownership/runtime/network were fenced above.
        replayBorrowed(reply, reconcileSelection: true);
        // This is real native selection data, not a fabricated latency event.
        // The existing groups path retains telemetry and updates derived
        // caches/selection guards in exactly the same way as the event stream.
        _applyGroupUpdatesImpl(
          RuntimeGroupsEvent(
            runtimeGeneration: runtimeGeneration,
            networkGeneration: networkGeneration,
            groups: [
              for (final entry in nativeSelections.entries)
                {'tag': entry.key, 'selected': entry.value},
            ],
          ),
        );
        selectionReconciled = true;
        return false;
      },
      acceptBorrowed: replayBorrowed,
      runRemaining: (remaining, startupLeaseToken) {
        if (scope == AutomaticUrlTestScope.full) {
          return _latencyCoordinator.runFull(
            reason: 'runtime_diagnostics_ready',
            mode: 'manual',
            includeOutboundTags: remaining,
            startupLeaseToken: startupLeaseToken,
          );
        }
        if (selectedMembers.isNotEmpty) {
          // The reservation covers the prepared leaf set. Do not prune its
          // active leaf via the usual group's freshness optimizer before the
          // native dispatch fence validates that reservation.
          if (startupLeaseToken > 0) {
            return _latencyCoordinator.runFull(
              reason: 'automatic_selected_group_runtime_diagnostics_ready',
              mode: 'manual',
              includeOutboundTags: remaining,
              startupLeaseToken: startupLeaseToken,
            );
          }
          return _latencyCoordinator.runMembers(
            tags: remaining,
            reason: 'automatic_selected_group_runtime_diagnostics_ready',
            force: false,
            hasFreshResult: _hasFreshUrlTestResult,
            isAvailable: (tag) => _urlTestProgressResultForTag(tag) == true,
            isCurrent: current,
            startupLeaseToken: startupLeaseToken,
          );
        }
        return _latencyCoordinator.runTarget(
          targetOutboundTag: remaining.single,
          reason: 'automatic_selected_runtime_diagnostics_ready',
          force: false,
          startupLeaseToken: startupLeaseToken,
        );
      },
    );
    if (selectionReconciled && selectionRetryAllowed && contextCurrent()) {
      // Recompute both selected coverage and the passive-result target once.
      // Re-prepare borrows the same native result rather than probing twice.
      return _runStartupGroupUrlTest(scope, selectionRetryAllowed: false);
    }
    return success;
  }

  Future<bool> _setProxyPinned(
    Subscription profile,
    String tag,
    bool pinned,
  ) async {
    try {
      var identity = SubscriptionStore.proxyPinIdentity(profile, tag);
      if (identity == null &&
          profile.outbounds.isEmpty &&
          profile.groups.isEmpty &&
          SubscriptionStore.getMetadata(profile.id)?.payloadRevision ==
              profile.payloadRevision) {
        final hydrated = await SubscriptionStore.withPayloadInBackground(
          profile,
        );
        if (hydrated.payloadRevision == profile.payloadRevision) {
          identity = SubscriptionStore.proxyPinIdentity(hydrated, tag);
        }
      }
      if (identity != null &&
          await SubscriptionStore.setProxyPinned(
            profile.id,
            tag,
            expectedIdentity: identity,
            expectedPayloadRevision: profile.payloadRevision,
            expectedPayloadGeneration: profile.payloadGeneration,
            pinned: pinned,
          )) {
        if (mounted) {
          final current = _subscriptions
              .where((entry) => entry.id == profile.id)
              .firstOrNull;
          final stored = SubscriptionStore.getMetadata(profile.id);
          if (current != null && stored != null) {
            setState(() {
              _subscriptions = _replaceSubscription(
                current.copyWith(proxyPins: stored.proxyPins),
              );
            });
          }
        }
        return true;
      }
    } catch (error) {
      AppLogStore.warning(
        'subscription',
        'Proxy pin write failed: ${error.runtimeType}',
      );
    }
    final l10n = _currentLocalizations;
    if (mounted && _activeProfileId == profile.id && l10n != null) {
      _showAppSnackBar(l10n.proxyPinFailed, tone: AppNoticeTone.error);
    }
    return false;
  }

  Subscription _withCurrentProxyPins(Subscription profile) {
    final stored = SubscriptionStore.getMetadata(profile.id);
    if (stored == null ||
        stored.payloadRevision != profile.payloadRevision ||
        mapEquals(stored.proxyPins, profile.proxyPins)) {
      return profile;
    }
    return profile.copyWith(proxyPins: stored.proxyPins);
  }

  Future<void> _addProxyChain(String detourTag, String targetRef) async {
    final subscription = _activeSubscription;
    if (subscription == null) {
      return;
    }
    _ensureActiveLookupCaches();
    final resolvedTarget = await _resolveProxyChainTarget(targetRef);
    if (resolvedTarget == null ||
        !mounted ||
        _activeProfileId != subscription.id) {
      return;
    }
    final target = resolvedTarget.outbound;
    final detour = detourTag.trim();
    if (detour.isEmpty) {
      return;
    }
    final tag = _newProxyChainTag(subscription);
    final targetName = resolvedTarget.name;
    final chain = SubscriptionProxyChain(
      tag: tag,
      name: 'chain · $targetName',
      targetTag: target.tag,
      detourTag: detour,
      targetSubscriptionId: resolvedTarget.subscriptionId,
      targetName: targetName,
      targetCountry: _normalizeCountryCode(target.info.country),
      targetConfig: Map<String, dynamic>.from(target.config),
    );
    await _upsertProxyChain(subscription, chain, selectAfterApply: false);
  }

  Future<void> _changeProxyChainDetour(
    String chainTag,
    String detourTag,
  ) async {
    final subscription = _activeSubscription;
    final existing = _proxyChainForTag(chainTag);
    if (subscription == null || existing == null) {
      return;
    }
    final detour = detourTag.trim();
    if (detour.isEmpty) {
      return;
    }
    final updated = existing.copyWith(detourTag: detour);
    await _upsertProxyChain(subscription, updated, selectAfterApply: false);
  }

  Future<void> _renameProxyChain(String chainTag, String name) async {
    final subscription = _activeSubscription;
    final existing = _proxyChainForTag(chainTag);
    if (subscription == null || existing == null) {
      return;
    }
    final normalizedName = name.trim();
    if (normalizedName.isEmpty || normalizedName == existing.name) {
      return;
    }
    Subscription? updated;
    await SubscriptionStore.updateMetadata(subscription.id, (current) {
      if (!current.proxyChains.any((chain) => chain.tag == chainTag)) {
        return current;
      }
      return updated = current.copyWith(
        proxyChains: [
          for (final chain in current.proxyChains)
            chain.tag == chainTag
                ? chain.copyWith(name: normalizedName)
                : chain,
        ],
      );
    }, includePayload: true);
    if (!mounted || _activeProfileId != subscription.id || updated == null) {
      return;
    }
    setState(() {
      _subscriptions = _replaceSubscription(updated!);
      _activeLookupSubscription = null;
      _selectedProxyTag = updated!.selectedProxyTag;
      _displayProxyCache =
          _displayProxyForSelectedTag(_selectedProxyTag) ?? _displayProxyCache;
      _applyRuntimeStateToDerivedCaches();
    });
    _saveStateSoon();
    _rebuildDerivedCaches();
  }

  Future<void> _removeProxyChain(String chainTag) async {
    final subscription = _activeSubscription;
    if (subscription == null) {
      return;
    }
    final normalizedTag = chainTag.trim();
    if (normalizedTag.isEmpty) {
      return;
    }
    Subscription? updated;
    await SubscriptionStore.updateMetadata(subscription.id, (current) {
      if (!current.proxyChains.any((chain) => chain.tag == normalizedTag)) {
        return current;
      }
      return updated = current.copyWith(
        proxyChains: current.proxyChains
            .where((chain) => chain.tag != normalizedTag)
            .toList(growable: false),
        selectedProxyTag: current.selectedProxyTag == normalizedTag
            ? ProxySelectionCatalog(
                current.outbounds,
                current.groups,
              ).defaultTag
            : current.selectedProxyTag,
      );
    }, includePayload: true);
    if (!mounted || _activeProfileId != subscription.id || updated == null) {
      return;
    }
    final nextSelectedTag = updated!.selectedProxyTag;
    setState(() {
      _subscriptions = _replaceSubscription(updated!);
      _activeLookupSubscription = null;
      _selectedProxyTag = nextSelectedTag;
      _displayProxyCache =
          _displayProxyForSelectedTag(nextSelectedTag) ?? _displayProxyCache;
      _applyRuntimeStateToDerivedCaches();
    });
    _saveStateSoon();
    _rebuildDerivedCaches();
    if (_connected) {
      AppLogStore.info(
        'proxy chain',
        'proxy chain removed; applying runtime config tag=$normalizedTag '
            'selected=$nextSelectedTag',
      );
      await _configCoordinator.emitCurrentConfigLogAsync(
        'proxy_chain_removed',
        restartRuntime: false,
      );
      if (mounted && _connected) {
        _scheduleGroupUrlTest(
          reason: 'proxy_chain_composition_changed',
          delay: const Duration(milliseconds: 2500),
        );
      }
    }
  }

  Future<void> _upsertProxyChain(
    Subscription subscription,
    SubscriptionProxyChain chain, {
    required bool selectAfterApply,
  }) async {
    final editing = subscription.proxyChains.any(
      (existing) => existing.tag == chain.tag,
    );
    Subscription? updated;
    await SubscriptionStore.updateMetadata(subscription.id, (current) {
      final existing = current.proxyChains
          .where((existing) => existing.tag == chain.tag)
          .firstOrNull;
      if (editing && existing == null) return current;
      if (!editing &&
          (existing != null ||
              reservedProxyTags.contains(chain.tag) ||
              current.outbounds.any((outbound) => outbound.tag == chain.tag) ||
              current.groups.any((group) => group.tag == chain.tag))) {
        return current;
      }
      final nextChain = editing
          ? existing!.copyWith(detourTag: chain.detourTag)
          : chain;
      final catalog = ProxySelectionCatalog(current.outbounds, current.groups);
      if (!catalog.manualSelectionTags.contains(nextChain.detourTag)) {
        return current;
      }
      final targetSourceId = nextChain.targetSourceId(current.id);
      final externalTarget = targetSourceId != current.id;
      if ((!editing &&
              current
                  .proxyChainTargetTagsFor(targetSourceId)
                  .contains(nextChain.targetTag)) ||
          (!externalTarget && nextChain.targetTag == nextChain.detourTag)) {
        return current;
      }
      final target = externalTarget
          ? _snapshotOutboundForProxyChain(nextChain)
          : current.outbounds
                    .where(
                      (outbound) =>
                          outbound.tag == nextChain.targetTag &&
                          !outbound.info.deleted,
                    )
                    .firstOrNull ??
                _snapshotOutboundForProxyChain(nextChain);
      if (target == null) return current;
      final config = SingboxConfigBuilder.buildProxyChainOutboundConfig(
        chain: nextChain,
        target: target,
        vpnInboundEnabled: _vpnInboundEnabled,
        tcpFastOpenEnabled: _experimentalTcpFastOpen,
        tcpMultiPathEnabled: _experimentalTcpMultiPath,
        tlsFragmentationMode: _tlsFragmentationMode,
        allowUntrustedProxyCertificates: _allowUntrustedProxyCertificates,
        supportsRealitySpiderX:
            _latencyCoordinator.capabilities.isLegacyContract ||
            _latencyCoordinator.capabilities.supportsRealitySpiderX,
      );
      if (config == null) return current;
      return updated = current.copyWith(
        proxyChains: [
          for (final existing in current.proxyChains)
            if (existing.tag != nextChain.tag) existing,
          nextChain,
        ],
        selectedProxyTag: selectAfterApply
            ? nextChain.tag
            : current.selectedProxyTag,
      );
    }, includePayload: true);
    if (!mounted || _activeProfileId != subscription.id || updated == null) {
      return;
    }
    setState(() {
      _subscriptions = _replaceSubscription(updated!);
      _activeLookupSubscription = null;
      _selectedProxyTag = updated!.selectedProxyTag;
      _displayProxyCache =
          _displayProxyForSelectedTag(_selectedProxyTag) ?? _displayProxyCache;
      _applyRuntimeStateToDerivedCaches();
    });
    _saveStateSoon();
    _rebuildDerivedCaches();
    if (_connected) {
      AppLogStore.info(
        'proxy chain',
        'proxy chain upserted; applying runtime config tag=${chain.tag} '
            'detour=${chain.detourTag} target=${chain.targetTag}',
      );
      await _configCoordinator.emitCurrentConfigLogAsync(
        'proxy_chain_upserted',
        restartRuntime: false,
      );
      if (mounted && _connected) {
        _scheduleGroupUrlTest(
          reason: 'proxy_chain_composition_changed',
          delay: const Duration(milliseconds: 2500),
        );
      }
    }
  }

  String _newProxyChainTag(Subscription subscription) {
    final usedTags = <String>{
      ...subscription.outbounds.map((outbound) => outbound.tag),
      ...subscription.groups.map((group) => group.tag),
      ...subscription.proxyChains.map((chain) => chain.tag),
      ...reservedProxyTags,
    };
    final base = 'chain-${DateTime.now().millisecondsSinceEpoch}';
    var tag = base;
    var index = 2;
    while (usedTags.contains(tag)) {
      tag = '$base-$index';
      index++;
    }
    return tag;
  }

  Outbound? _snapshotOutboundForProxyChain(SubscriptionProxyChain chain) {
    if (chain.targetConfig.isEmpty || chain.targetTag.trim().isEmpty) {
      return null;
    }
    final config = Map<String, dynamic>.from(chain.targetConfig);
    config['tag'] = chain.targetTag.trim();
    return Outbound(
      tag: chain.targetTag.trim(),
      name: chain.targetName.trim().isEmpty
          ? chain.targetTag.trim()
          : chain.targetName.trim(),
      config: config,
      info: OutboundInfo(country: chain.targetCountry),
    );
  }

  Outbound? _targetOutboundForProxyChain(SubscriptionProxyChain chain) {
    final activeId = _activeSubscription?.id ?? '';
    final targetSubscriptionId = chain.targetSubscriptionId.trim();
    if (targetSubscriptionId.isNotEmpty && targetSubscriptionId != activeId) {
      return _snapshotOutboundForProxyChain(chain);
    }
    return _activeOutboundByTagLookup[chain.targetTag] ??
        _snapshotOutboundForProxyChain(chain);
  }

  String _proxyDisplayNameForTag(String tag) {
    final normalized = normalizeProxySelectionTag(tag);
    if (normalized.isEmpty) {
      return '';
    }
    return _displayProxyForSelectedTag(normalized)?.displayName ??
        (isLowestProxyTag(normalized)
            ? lowestProxyBaseLabel(normalized)
            : normalized);
  }

  void _setLocale(String localeCode) {
    _applySettingsChange(() => _settings.setLocale(localeCode));
  }

  void _setThemePreference(AppThemePreference preference) {
    _applySettingsChange(() => _settings.setThemePreference(preference));
  }

  void _setHapticEnabled(bool value) {
    _applySettingsChange(() => _settings.setHapticEnabled(value));
  }

  void _setAutoConnectOnLaunch(bool value) {
    _applySettingsChange(() => _settings.setAutoConnectOnLaunch(value));
  }

  Future<void> _requestAddQuickSettingsTile() async {
    final result = await QuickSettingsTileInstaller.requestAdd();
    final currentContext = _navigatorKey.currentContext;
    if (!mounted || currentContext == null || !currentContext.mounted) return;
    final l10n = AppLocalizations.of(currentContext);
    final message = switch (result) {
      QuickSettingsTileAddResult.manual => l10n.quickSettingsTileManualHint,
      QuickSettingsTileAddResult.alreadyAdded =>
        l10n.quickSettingsTileAlreadyAdded,
      QuickSettingsTileAddResult.unavailable => l10n.quickSettingsTileAddFailed,
      _ => null,
    };
    if (message != null) _showAppSnackBar(message);
  }

  void _setStatusNotificationEnabled(bool value) {
    _applySettingsChange(() => _settings.setStatusNotificationEnabled(value));
    _lastVpnNotificationPresentationSignature = '';
    _scheduleVpnNotificationSync();
    if (value) {
      unawaited(_requestNotificationPermissionIfNeeded(force: true));
    }
  }

  void _setNotificationTrafficDisplayMode(
    NotificationTrafficDisplayMode value,
  ) {
    _applySettingsChange(
      () => _settings.setNotificationTrafficDisplayMode(value),
    );
    _lastVpnNotificationPresentationSignature = '';
    _scheduleVpnNotificationSync();
  }

  void _setNotificationTrafficRefreshSeconds(int value) {
    _applySettingsChange(
      () => _settings.setNotificationTrafficRefreshSeconds(value),
    );
    _lastVpnNotificationPresentationSignature = '';
    _scheduleVpnNotificationSync();
  }

  void _setHideServerIp(bool value) {
    _applySettingsChange(() => _settings.setHideServerIp(value));
  }

  void _setHomeNavigationMode(HomeNavigationMode value) {
    if (_settings.homeNavigationMode == value) return;
    _proxyPanelOpen = false;
    _tabbedProxyListRetained = false;
    _applySettingsChange(() => _settings.setHomeNavigationMode(value));
    _scheduleProxyListCacheRelease();
  }

  void _setBottomNavigationStyle(BottomNavigationStyle value) {
    _applySettingsChange(() => _settings.setBottomNavigationStyle(value));
  }

  void _setAllowUntrustedProxyCertificates(bool value) {
    _applySettingsChange(
      () => _settings.setAllowUntrustedProxyCertificates(value),
    );
  }

  void _setAllowUntrustedSubscriptionCertificates(bool value) {
    _applySettingsChange(
      () => _settings.setAllowUntrustedSubscriptionCertificates(value),
    );
  }

  void _setProxySort(ProxySort value) {
    _applySettingsChange(() => _settings.setProxySort(value.name));
  }

  void _setProxyHideUnavailable(bool value) {
    _applySettingsChange(() => _settings.setProxyHideUnavailable(value));
  }

  void _setAccentColor(String hex) {
    _applySettingsChange(() => _settings.setAccentColor(hex));
  }

  void _setVpnMtu(int value) {
    _applySettingsChange(() => _settings.setVpnMtu(value));
  }

  void _setVpnStrictRoute(bool value) {
    _applySettingsChange(() => _settings.setVpnStrictRoute(value));
  }

  void _setVpnEnableIpv6(bool value) {
    _applySettingsChange(() => _settings.setVpnEnableIpv6(value));
  }

  void _setVpnTunImplementation(TunImplementationPreference value) {
    _applySettingsChange(() => _settings.setVpnTunImplementation(value));
  }

  void _setProxyInboundEnabled(bool value) {
    _applySettingsChange(() => _settings.setProxyInboundEnabled(value));
  }

  void _setProxyAllowLan(bool value) {
    _applySettingsChange(() => _settings.setProxyAllowLan(value));
  }

  void _setProxyMixedPort(int value) {
    _applySettingsChange(() => _settings.setProxyMixedPort(value));
  }

  void _setInboundConnectionMode(InboundConnectionMode value) {
    _applySettingsChange(() => _settings.setInboundConnectionMode(value));
  }

  void _setProxyPassword(String value) {
    _applySettingsChange(() => _settings.setProxyPassword(value));
  }

  void _setProxyUsername(String value) {
    _applySettingsChange(() => _settings.setProxyUsername(value));
  }

  void _setDnsDirectPreset(String value) {
    _applySettingsChange(() => _settings.setDnsDirectPreset(value));
  }

  void _setDnsDirectResolver(String value) {
    _applySettingsChange(() => _settings.setDnsDirectResolver(value));
  }

  void _setDnsProxyPreset(String value) {
    _applySettingsChange(() => _settings.setDnsProxyPreset(value));
  }

  void _setDnsProxyResolver(String value) {
    _applySettingsChange(() => _settings.setDnsProxyResolver(value));
  }

  void _setDnsSecureOnly(bool value) {
    _applySettingsChange(() => _settings.setDnsSecureOnly(value));
  }

  void _setDnsDirectThroughProxy(bool value) {
    _applySettingsChange(() => _settings.setDnsDirectThroughProxy(value));
  }

  void _setUrlTestUrl(String value) {
    _applySettingsChange(() => _settings.setUrlTestUrl(value));
  }

  void _setUrlTestIntervalSeconds(int value) {
    _applySettingsChange(() => _settings.setUrlTestIntervalSeconds(value));
    _periodicUrlTestDeadline.clear();
    if (_groupUrlTestScheduler.pendingReason == 'periodic') {
      _schedulePeriodicGroupUrlTest();
    }
  }

  void _setUrlTestTimeoutSeconds(int value) {
    _applySettingsChange(() => _settings.setUrlTestTimeoutSeconds(value));
  }

  void _setUrlTestConcurrency(int value) {
    _applySettingsChange(() => _settings.setUrlTestConcurrency(value));
  }

  void _setUrlTestUnavailableCheckIntervalSeconds(int value) {
    _applySettingsChange(
      () => _settings.setUrlTestUnavailableCheckIntervalSeconds(value),
    );
  }

  void _setAutoCheckServers(bool value) {
    AppLogStore.info('settings', 'autoCheckServers changed value=$value');
    _applySettingsChange(() => _settings.setAutoCheckServers(value));
    _periodicUrlTestDeadline.clear();
    if (!value) {
      _groupUrlTestScheduler.cancel();
      _latencyCoordinator.cancelAutomaticSession();
    }
    if (_connected) {
      _scheduleGroupUrlTest(
        reason: 'auto_check_setting_changed',
        delay: const Duration(milliseconds: 500),
      );
    }
  }

  void _setLocationLookupLimit(int value) {
    _applySettingsChange(() => _settings.setLocationLookupLimit(value));
  }

  void _setLocationLookupTimeoutSeconds(int value) {
    _applySettingsChange(
      () => _settings.setLocationLookupTimeoutSeconds(value),
    );
  }

  void _setLocationLookupConcurrency(int value) {
    _applySettingsChange(() => _settings.setLocationLookupConcurrency(value));
  }

  Color? get _seedColor {
    if (_accentColorHex == 'default') return _dynamicLightScheme?.primary;
    final parsed = int.tryParse(_accentColorHex, radix: 16);
    if (parsed == null) return null;
    return Color(0xFF000000 | parsed);
  }

  void _refreshThemeCache() {
    final useDynamicScheme =
        _accentColorHex == 'default' && _dynamicLightScheme != null;
    final seedColor = _seedColor;

    if (useDynamicScheme) {
      _lightTheme = buildAppTheme(
        Brightness.light,
        dynamicLightScheme: _dynamicLightScheme,
        dynamicDarkScheme: _dynamicDarkScheme,
      );
      _darkTheme = buildAppTheme(
        Brightness.dark,
        dynamicLightScheme: _dynamicLightScheme,
        dynamicDarkScheme: _dynamicDarkScheme,
      );
      _amoledTheme = buildAmoledTheme(
        dynamicLightScheme: _dynamicLightScheme,
        dynamicDarkScheme: _dynamicDarkScheme,
      );
    } else {
      _lightTheme = buildAppTheme(Brightness.light, seedColor: seedColor);
      _darkTheme = buildAppTheme(Brightness.dark, seedColor: seedColor);
      _amoledTheme = buildAmoledTheme(seedColor: seedColor);
    }
  }

  Future<void> _reloadSubscriptions({
    String? expectedActiveProfileId,
    String? preferredSubscriptionId,
    String? preferredProxyTag,
    bool applyRuntime = true,
    bool logSkippedRuntimeConfig = true,
    bool resetRuntimeState = false,
    bool restartRuntimeOnApply = false,
    bool urlTestAfterApply = false,
    bool automatic = false,
  }) async {
    if (automatic) {
      do {
        if (!await _waitForAutomaticSubscriptionApply() || !mounted) return;
      } while (Platform.isAndroid &&
          (!_foregroundLifecycleActive ||
              _automaticSubscriptionUpdatesBlocked ||
              _activeAppUpdateDownload != null));
      _automaticSubscriptionApplyInFlight = true;
    }
    try {
      Future<void> reload() => _reloadSubscriptionsNow(
        expectedActiveProfileId: expectedActiveProfileId,
        preferredSubscriptionId: preferredSubscriptionId,
        preferredProxyTag: preferredProxyTag,
        applyRuntime: applyRuntime,
        logSkippedRuntimeConfig: logSkippedRuntimeConfig,
        resetRuntimeState: resetRuntimeState,
        restartRuntimeOnApply: restartRuntimeOnApply,
        urlTestAfterApply: urlTestAfterApply,
        waitForHydration: automatic,
      );
      if (automatic && Platform.isAndroid) {
        await _appUpdateService.withAutomaticSubscriptionApply(reload);
      } else {
        await reload();
      }
    } finally {
      if (automatic) {
        _automaticSubscriptionApplyInFlight = false;
      }
      _startSubscriptionAutoRefresh(syncBackground: !automatic);
    }
  }

  Future<void> _reloadSubscriptionsNow({
    String? expectedActiveProfileId,
    String? preferredSubscriptionId,
    String? preferredProxyTag,
    required bool applyRuntime,
    required bool logSkippedRuntimeConfig,
    required bool resetRuntimeState,
    required bool restartRuntimeOnApply,
    required bool urlTestAfterApply,
    required bool waitForHydration,
  }) async {
    final resolved = await _subscriptionCoordinator.resolveMetadata(
      activeSubscriptionId: preferredSubscriptionId ?? _activeProfileId,
      selectedProxyTag: preferredProxyTag ?? _selectedProxyTag,
      preferSelectedProxyTag: preferredProxyTag?.trim().isNotEmpty == true,
    );
    final subscriptions = resolved.subscriptions;
    final normalized = resolved.normalized;

    bool canReload() =>
        mounted &&
        (expectedActiveProfileId == null ||
            expectedActiveProfileId == _activeProfileId);
    if (!canReload()) {
      return;
    }

    final nextActiveId = normalized.activeSubscriptionId;
    final activeChanged = nextActiveId != _activeProfileId;
    final previous = _activeSubscription;
    final nextMetadata = subscriptions
        .where((sub) => sub.id == nextActiveId)
        .firstOrNull;
    if (applyRuntime &&
        _connected &&
        !activeChanged &&
        previous != null &&
        previous.outbounds.isNotEmpty &&
        nextMetadata != null &&
        (nextMetadata.payloadRevision.isEmpty ||
            nextMetadata.payloadRevision != previous.payloadRevision)) {
      await _scheduleActiveSubscriptionHydration(
        activeSubscriptionId: nextActiveId,
        selectedProxyTag: normalized.selectedProxyTag,
        preserveRuntimeState: true,
        applyRuntime: true,
        logSkippedRuntimeConfig: logSkippedRuntimeConfig,
        restartRuntimeOnApply: restartRuntimeOnApply,
        urlTestAfterApply: urlTestAfterApply,
        validateBeforePublishing: true,
      );
      return;
    }
    final shouldResetRuntimeState = activeChanged || resetRuntimeState;
    if ((shouldResetRuntimeState || applyRuntime) &&
        _offlineUrlTestSession != null &&
        !_offlineUrlTestSession!.isTerminal) {
      if (!await _cancelOfflineProbeForConfigChange('subscription_changed')) {
        return;
      }
      if (!canReload()) return;
    }
    final preserveLatencyDuringReload =
        resetRuntimeState && !activeChanged && _connected;
    final previousSelectedTag = _selectedProxyTag;
    if (shouldResetRuntimeState) {
      _latencyCoordinator.cancel();
    }

    setState(() {
      ref
          .read(subscriptionCatalogProvider.notifier)
          .replace(
            subscriptions: subscriptions,
            activeProfileId: nextActiveId,
            selectedProxyTag: normalized.selectedProxyTag,
          );
      _lastEmptyAfterDropInvalidWarningSubscriptionId = null;
      if (shouldResetRuntimeState) {
        if (!preserveLatencyDuringReload) {
          _offlineUrlTestSession = null;
          _offlineProbeConfig = null;
          _runtimeLatencies.clear();
          _unavailableLatencyTags.clear();
          _invalidatedLatencyTags.clear();
          _latencyErrors.clear();
          _latencyFailureCounts.clear();
        }
        _runtimeGroupSelections.clear();
        _lowestLatency = null;
        _runtimeLowestOutboundTag = null;
        _runtimeLowestSelections.clear();
        _clearLastStartedBuildCache();
      }
      _applyMetadataActiveProfile(
        subscriptions,
        normalized.activeSubscriptionId,
        clearProxyCache:
            (shouldResetRuntimeState && !preserveLatencyDuringReload) ||
            _activeProfileCache == null,
      );
    });
    if (shouldResetRuntimeState && !preserveLatencyDuringReload) {
      // The header counters describe the servers of the profile that was
      // active before this reload, and its latency map is now gone.
      _urlTestCancelled = false;
      _updateUrlTestProgress(isRunning: false, isCancelled: false);
    }
    unawaited(_syncQuickSettingsTileLabel());
    if (_connected) {
      _scheduleActiveOutboundIpRefresh();
    }
    if (subscriptions.isNotEmpty) {
      final hydration = _scheduleActiveSubscriptionHydration(
        activeSubscriptionId: normalized.activeSubscriptionId,
        selectedProxyTag: normalized.selectedProxyTag,
        preserveRuntimeState:
            !shouldResetRuntimeState || preserveLatencyDuringReload,
        applyRuntime: applyRuntime,
        logSkippedRuntimeConfig: logSkippedRuntimeConfig,
        restartRuntimeOnApply: restartRuntimeOnApply,
        urlTestAfterApply: urlTestAfterApply,
      );
      if (waitForHydration) {
        await hydration;
      } else {
        unawaited(hydration);
      }
    } else if (applyRuntime) {
      _configCoordinator.emitCurrentConfigLog(
        'subscriptions reloaded',
        restartRuntime: restartRuntimeOnApply,
      );
    } else if (logSkippedRuntimeConfig) {
      unawaited(
        _configCoordinator.logCurrentSingboxConfig(
          'subscriptions reloaded (runtime skipped)',
        ),
      );
    }
    if (activeChanged || previousSelectedTag != normalized.selectedProxyTag) {
      _saveStateSoon();
    }
  }

  Future<void> _scheduleActiveSubscriptionHydration({
    required String activeSubscriptionId,
    required String selectedProxyTag,
    required bool preserveRuntimeState,
    required bool applyRuntime,
    required bool logSkippedRuntimeConfig,
    bool restartRuntimeOnApply = false,
    bool urlTestAfterApply = false,
    bool validateBeforePublishing = false,
  }) {
    final generation = _subscriptionCoordinator.beginHydration();
    final exclusionRulesByProfile = _settings.proxyExclusionsByProfile;
    final selectionGeneration = _proxySelection.generation;
    return (() async {
      final resolved = await _subscriptionCoordinator.resolveSubscriptions(
        activeSubscriptionId: activeSubscriptionId,
        selectedProxyTag: selectedProxyTag,
        preserveRuntimeState: preserveRuntimeState,
        runtimeSnapshot: _currentSubscriptionRuntimeSnapshot(
          preserveRuntimeState: preserveRuntimeState,
        ),
        buildFullProxyList: _fullProxyListCacheRequested,
        exclusionRulesByProfile: exclusionRulesByProfile,
      );
      if (!mounted ||
          !_subscriptionCoordinator.isHydrationCurrent(generation)) {
        return;
      }
      final normalized = resolved.normalized;
      final activeStillExpected =
          _activeProfileId == activeSubscriptionId ||
          _activeProfileId == normalized.activeSubscriptionId;
      if (!activeStillExpected) {
        return;
      }

      final previousActiveId = _activeProfileId;
      final previousSelectedTag = _selectedProxyTag;
      final activeChanged = normalized.activeSubscriptionId != previousActiveId;
      final previousLiveSubscription =
          validateBeforePublishing && _connected && !activeChanged
          ? _activeSubscription
          : null;
      final shouldResetRuntimeState = activeChanged || !preserveRuntimeState;
      final preserveLatencyDuringReload =
          !preserveRuntimeState && !activeChanged && _connected;
      final subscriptions = [
        for (final subscription in resolved.subscriptions)
          subscription.id == normalized.activeSubscriptionId
              ? _withCurrentProxyPins(subscription)
              : subscription,
      ];
      if (previousLiveSubscription != null) {
        final candidate = subscriptions.firstWhere(
          (sub) => sub.id == previousActiveId,
        );
        final rules = _exclusionsFor(candidate);
        bool stillCurrent() =>
            mounted &&
            _subscriptionCoordinator.isHydrationCurrent(generation) &&
            _activeProfileId == previousActiveId &&
            selectionGeneration == _proxySelection.generation &&
            identical(rules, _exclusionsFor(candidate));

        final SingboxConfigBuildResult preview;
        try {
          preview = await _configCoordinator.buildRoutingPreviewConfig(
            subscriptionOverride: (
              subscription: rules.runtimeSubscription(candidate),
              selectedTag: normalized.selectedProxyTag,
            ),
          );
        } catch (error) {
          if (!stillCurrent()) return;
          // The store already has the new payload. A rejected preview (e.g.
          // all servers excluded) must not leave the old catalog after stop.
          _subscriptionReloadDeferredUntilDisconnect = previousActiveId;
          AppLogStore.warning(
            'subscription refresh',
            'Live config preview failed (${error.runtimeType}); '
                'keeping the active subscription until disconnect',
          );
          if (!_connected) await _reloadDeferredSubscriptionAfterStop();
          return;
        }
        if (!stillCurrent()) return;
        if (_connected &&
            (preview.selectorDefaultTag == xrayProfileRejectTag ||
                preview.startableOutboundCount == 0)) {
          _subscriptionReloadDeferredUntilDisconnect = previousActiveId;
          AppLogStore.warning(
            'subscription refresh',
            'Updated profile has no usable selected route; '
                'keeping the active subscription until disconnect',
          );
          return;
        }
      }
      if (_subscriptionReloadDeferredUntilDisconnect ==
          normalized.activeSubscriptionId) {
        _subscriptionReloadDeferredUntilDisconnect = null;
      }
      if (shouldResetRuntimeState) {
        _latencyCoordinator.cancel();
      }
      setState(() {
        ref
            .read(subscriptionCatalogProvider.notifier)
            .replace(
              subscriptions: subscriptions,
              activeProfileId: normalized.activeSubscriptionId,
              selectedProxyTag: normalized.selectedProxyTag,
            );
        if (shouldResetRuntimeState) {
          if (!preserveLatencyDuringReload) {
            _offlineUrlTestSession = null;
            _offlineProbeConfig = null;
            _runtimeLatencies.clear();
            _unavailableLatencyTags.clear();
            _invalidatedLatencyTags.clear();
            _latencyErrors.clear();
            _latencyFailureCounts.clear();
          }
          _runtimeGroupSelections.clear();
          _lowestLatency = null;
          _runtimeLowestOutboundTag = null;
          _runtimeLowestSelections.clear();
        }
        final proxyCache = resolved.proxyCache;
        final id = normalized.activeSubscriptionId;
        if (proxyCache != null &&
            identical(
              exclusionRulesByProfile[id],
              _settings.proxyExclusionsByProfile[id],
            )) {
          _applyProxyCacheBuildResult(proxyCache);
        } else if (proxyCache != null) {
          _rebuildDerivedCaches();
        } else {
          _applyMetadataActiveProfile(
            subscriptions,
            normalized.activeSubscriptionId,
            clearProxyCache:
                shouldResetRuntimeState && !preserveLatencyDuringReload,
          );
        }
      });
      if (shouldResetRuntimeState && !preserveLatencyDuringReload) {
        _urlTestCancelled = false;
        _updateUrlTestProgress(isRunning: false, isCancelled: false);
      }
      unawaited(_syncQuickSettingsTileLabel());
      if (_connected) {
        _scheduleActiveOutboundIpRefresh();
      }
      if (applyRuntime) {
        final publishedSubscription = _activeSubscription;
        final result = await _configCoordinator.emitCurrentConfigLogAsync(
          'subscriptions reloaded',
          restartRuntime: restartRuntimeOnApply,
        );
        if (!mounted) return;
        final active = _activeSubscription;
        if (previousLiveSubscription != null &&
            result.status == SingboxConfigApplyStatus.failed &&
            _configCoordinator.isCurrentApplyResult(result) &&
            _connected &&
            selectionGeneration == _proxySelection.generation &&
            active != null &&
            active.id == previousActiveId &&
            publishedSubscription != null &&
            (identical(active, publishedSubscription) ||
                (active.payloadRevision.isNotEmpty &&
                    active.payloadRevision ==
                        publishedSubscription.payloadRevision))) {
          _subscriptionReloadDeferredUntilDisconnect = previousActiveId;
          _runtimeOperations.synchronizeSelection(previousSelectedTag);
          setState(() {
            ref
                .read(subscriptionCatalogProvider.notifier)
                .replace(
                  subscriptions: _replaceSubscription(
                    _withCurrentProxyPins(previousLiveSubscription),
                  ),
                  activeProfileId: previousActiveId,
                  selectedProxyTag: previousSelectedTag,
                );
            _rebuildDerivedCaches();
          });
          _resetActiveProxyIpState(rebuild: false);
          unawaited(_syncQuickSettingsTileLabel());
          _scheduleActiveOutboundIpRefresh();
          AppLogStore.warning(
            'subscription refresh',
            'Live config failed to apply; keeping the active subscription until disconnect',
          );
          return;
        }
        if (urlTestAfterApply && result.success && _connected) {
          _scheduleGroupUrlTest(
            reason: 'subscription_composition_changed',
            delay: const Duration(milliseconds: 2500),
          );
        }
      } else if (logSkippedRuntimeConfig) {
        unawaited(
          _configCoordinator.logCurrentSingboxConfig(
            'subscriptions reloaded (runtime skipped)',
          ),
        );
      }
      if (activeChanged || previousSelectedTag != normalized.selectedProxyTag) {
        _saveStateSoon();
      }
    })();
  }

  SubscriptionRuntimeSnapshot _currentSubscriptionRuntimeSnapshot({
    required bool preserveRuntimeState,
  }) {
    if (!preserveRuntimeState) {
      return const SubscriptionRuntimeSnapshot();
    }
    return SubscriptionRuntimeSnapshot(
      lowestLatency: _lowestLatency,
      runtimeLowestOutboundTag: _runtimeLowestOutboundTag,
      runtimeLowestSelections: Map<String, String>.from(
        _runtimeLowestSelections,
      ),
      urlTestInFlight: _urlTestInFlight,
      runtimeLatencies: Map<String, int>.from(_runtimeLatencies),
      unavailableLatencyTags: Set<String>.from(_unavailableLatencyTags),
      latencyErrors: Map<String, String>.from(_latencyErrors),
      runtimeGroupSelections: Map<String, String>.from(_runtimeGroupSelections),
    );
  }

  Future<bool> _ensureActiveSubscriptionHydratedForRuntime() {
    return _subscriptionCoordinator.ensureActiveHydrated(
      _hydrateActiveSubscriptionForUse,
    );
  }

  Future<bool> _hydrateActiveSubscriptionForUse(int generation) async {
    final activeSubscription = _activeSubscription;
    if (activeSubscription == null) {
      return true;
    }
    final loadDeferredReload =
        !_connected &&
        !_runtimeIntent.explicitStopInProgress &&
        _subscriptionReloadDeferredUntilDisconnect == activeSubscription.id;
    if (activeSubscription.outbounds.isNotEmpty && !loadDeferredReload) {
      return true;
    }
    final hydrateStopwatch = Stopwatch()..start();
    final exclusionRules = _exclusionsFor(activeSubscription);
    final hydrated = await _subscriptionCoordinator.hydrateActiveSubscription(
      metadata: activeSubscription,
      selectedProxyTag: _selectedProxyTag,
      preferSelectedProxyTag: _selectedProxyTag.trim().isNotEmpty,
      preserveRuntimeState: true,
      runtimeSnapshot: _currentSubscriptionRuntimeSnapshot(
        preserveRuntimeState: true,
      ),
      buildFullProxyList: _fullProxyListCacheRequested,
      exclusionRules: exclusionRules,
    );
    hydrateStopwatch.stop();
    AppLogStore.info(
      'subscription metrics',
      'activePayloadHydratedMs=${hydrateStopwatch.elapsedMilliseconds} '
          'subId=${activeSubscription.id} '
          'proxyCount=${hydrated.subscription.outbounds.length}',
    );
    if (!mounted || !_subscriptionCoordinator.isHydrationCurrent(generation)) {
      return false;
    }
    if (_activeProfileId != activeSubscription.id) {
      return false;
    }
    if (loadDeferredReload) {
      if (_connected || _runtimeIntent.explicitStopInProgress) return false;
      _subscriptionReloadDeferredUntilDisconnect = null;
    }
    setState(() {
      _subscriptions = _replaceSubscription(
        _withCurrentProxyPins(hydrated.subscription),
      );
      final presentationSnapshot = hydrated.presentationSnapshot;
      if (presentationSnapshot != null &&
          !_exclusionsFor(hydrated.subscription).hasActiveExclusions) {
        _proxyPresentationSnapshots.seed(
          hydrated.subscription,
          presentationSnapshot,
        );
      }
      _selectedProxyTag = hydrated.normalized.selectedProxyTag;
      if (identical(exclusionRules, _exclusionsFor(hydrated.subscription))) {
        _applyProxyCacheBuildResult(hydrated.proxyCache);
      } else {
        _rebuildDerivedCaches();
      }
    });
    _replayPendingRuntimeGroups();
    unawaited(_syncQuickSettingsTileLabel());
    return true;
  }

  Future<void> _showSubscriptionsPage({
    bool openAddOnStart = false,
    String? targetProfileId,
  }) async {
    if (_navigatorKey.currentContext == null) return;

    final activeProfileId = _activeProfileId;
    final selectedProxyTag = _selectedProxyTag;
    // The metadata loader snapshots Hive before its first await. Let it run
    // alongside the sheet animation instead of blocking the sheet entrance.
    final beforeMetadataFingerprint = _subscriptionCoordinator
        .metadataFingerprint();
    final activeAtOpen = _activeSubscription;
    final activeMetadata = SubscriptionStore.getMetadata(activeProfileId);
    final useHydratedRuntime =
        activeAtOpen?.id == activeProfileId &&
        activeMetadata?.payloadRevision == activeAtOpen?.payloadRevision &&
        (activeAtOpen!.outbounds.isNotEmpty ||
            (activeMetadata?.cachedVisibleProxyCount ?? 0) <= 0);
    // A stale/unhydrated active profile is uncommon; preserve the store-based
    // baseline in that case, before the sheet can edit the profile.
    final beforeStoreRuntimeFingerprint = useHydratedRuntime
        ? null
        : await _subscriptionCoordinator.runtimeFingerprintFromStore(
            activeProfileId,
          );
    final context = _navigatorKey.currentContext;
    if (!mounted || context == null || !context.mounted) return;
    final subscriptionPageResult = await showModalBottomSheet<Object?>(
      context: context,
      isScrollControlled: true,
      enableDrag: false,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => SubscriptionsPage(
        activeSubscriptionId: _activeProfileId,
        openAddOnStart: openAddOnStart,
        targetProfileId: targetProfileId,
        hapticEnabled: _hapticEnabled,
        allowUntrustedSubscriptionCertificates:
            _allowUntrustedSubscriptionCertificates,
      ),
    );
    final selectedProfileId = subscriptionPageResult is String
        ? subscriptionPageResult
        : null;

    if (!mounted) return;
    final metadataBefore = await beforeMetadataFingerprint;
    final metadataAfter = await _subscriptionCoordinator.metadataFingerprint();
    // Every sheet operation that changes a profile writes metadata (including
    // the payload revision for config changes). Ping/location-only payload
    // writes do not require a runtime reload. Avoid decoding thousands of
    // outbounds just because an unchanged sheet was dismissed.
    if (selectedProfileId == null && metadataBefore == metadataAfter) {
      AppLogStore.info(
        'subscription',
        'subscriptions page closed without changes; runtime reload skipped',
      );
      return;
    }

    final beforeActiveRuntimeFingerprint = selectedProfileId != null
        ? null
        : useHydratedRuntime
        ? _subscriptionCoordinator.runtimeFingerprint(activeAtOpen)
        : beforeStoreRuntimeFingerprint;
    final afterActiveRuntimeFingerprint = selectedProfileId == null
        ? await _subscriptionCoordinator.runtimeFingerprintFromStore(
            activeProfileId,
          )
        : null;
    final session = SubscriptionProfilePageSession(
      activeProfileId: activeProfileId,
      selectedProxyTag: selectedProxyTag,
      metadataFingerprint: metadataBefore,
      activeRuntimeFingerprint: beforeActiveRuntimeFingerprint,
    );
    final decision = _subscriptionProfileFlow.decide(
      session: session,
      selectedProfileId: selectedProfileId,
      afterMetadataFingerprint: metadataAfter,
      afterActiveRuntimeFingerprint: afterActiveRuntimeFingerprint,
      // runtimeFingerprintFromStore only answers null for an id that is no
      // longer in the store, so a missing fingerprint for a profile that was
      // active when the sheet opened means it was deleted.
      activeProfileRemoved:
          session.activeProfileId.trim().isNotEmpty &&
          afterActiveRuntimeFingerprint == null,
      runtimeActiveOrRequested: _runtimeActiveOrRequested,
      connected: _connected,
    );
    if (!decision.shouldReload) {
      AppLogStore.info(
        'subscription',
        'subscriptions page closed without changes; runtime reload skipped',
      );
      return;
    }

    if (decision.shouldStopRuntime) {
      if (decision.isProfileSwitch) {
        _haptic();
      }
      await _proxySelection.waitForPersistence();
      if (!mounted) {
        return;
      }
      AppLogStore.info(
        'subscription',
        'runtime stop requested reason=${decision.stopReason} '
            'from=$_activeProfileId '
            'to=${decision.reloadPlan!.preferredSubscriptionId} '
            'running=$_runtimeActiveOrRequested',
      );
      final stopped = await _stopRuntime(
        reason: decision.stopReason!,
        allowQueuedRestart: false,
      );
      if (!mounted) {
        return;
      }
      // Keep the in-memory active profile aligned with the still-running
      // tunnel. The deleted store entry can be reconciled after a later stop.
      if (!decision.canApplyReloadAfterStop(stopped)) {
        if (decision.stopReason == 'active_profile_deleted') {
          _deferredProfileDeletionReload.defer(session.activeProfileId);
        }
        return;
      }
      if (decision.stopReason == 'active_profile_deleted' &&
          _activeProfileId != session.activeProfileId) {
        // A prior failed stop may have reconciled the catalog inside this
        // successful stop. Avoid applying the same reload twice.
        return;
      }
    }

    final reloadPlan = decision.reloadPlan!;
    await _reloadSubscriptions(
      preferredSubscriptionId: reloadPlan.preferredSubscriptionId,
      preferredProxyTag: reloadPlan.preferredProxyTag,
      applyRuntime: reloadPlan.applyRuntime,
      resetRuntimeState: reloadPlan.resetRuntimeState,
      restartRuntimeOnApply: reloadPlan.restartRuntimeOnApply,
      urlTestAfterApply: reloadPlan.urlTestAfterApply,
    );
  }

  Future<void> _showSettingsPage() async {
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    await navigator.push(
      MaterialPageRoute<void>(builder: _buildSettingsPresentation),
    );
  }

  SettingsPage _buildSettingsPresentation(BuildContext _) {
    return SettingsPresentationBuilder(
      callbacks: SettingsPresentationCallbacks(
        openGeneral: _showGeneralSettingsPage,
        openDns: _showDnsSettingsPage,
        openSubscriptions: _showSubscriptionsSettingsPage,
        openInbound: _showInboundSettingsPage,
        openRouting: _showRoutingSettingsPage,
        openSecurity: _showSecuritySettingsPage,
        importBackup: () => unawaited(
          _runSettingsBackupAction(SettingsBackupAction.importFile),
        ),
        exportSettings: () => unawaited(
          _runSettingsBackupAction(SettingsBackupAction.exportSettings),
        ),
        exportEncryptedProfile: () => unawaited(
          _runSettingsBackupAction(SettingsBackupAction.exportEncryptedProfile),
        ),
        exportPlainProfile: () => unawaited(
          _runSettingsBackupAction(SettingsBackupAction.exportPlainProfile),
        ),
        resetSettings: () => unawaited(_resetSettingsToDefaults()),
        openExperimental: _showExperimentalSettingsPage,
        openCore: _showCoreSettingsPage,
        openLogs: _showLogsPage,
        openSpeedTest: Platform.isAndroid ? _showSpeedTestPage : null,
        openAbout: _showAboutSettingsPage,
      ),
    ).build();
  }

  Future<List<Map<String, dynamic>>> _warmInstalledApps() {
    return _installedAppsWarmupFuture ??= _loadInstalledApps(
      _installedAppsCacheGeneration,
    );
  }

  Future<List<Map<String, dynamic>>> _loadInstalledApps(int generation) async {
    try {
      final items = await _singboxRuntime.getInstalledApps();
      if (mounted && generation == _installedAppsCacheGeneration) {
        _installedAppsCache = items;
        ref.read(installedAppsCacheProvider.notifier).update(items);
      }
      return items;
    } finally {
      // Memory pressure can invalidate one request while its replacement is
      // already running. A stale completion must not release that new lease.
      if (generation == _installedAppsCacheGeneration) {
        _installedAppsWarmupFuture = null;
      }
    }
  }

  void _clearInstalledAppsCache() {
    _installedAppsCacheGeneration++;
    _installedAppsWarmupFuture = null;
    _installedAppsCache = const <Map<String, dynamic>>[];
    ref
        .read(installedAppsCacheProvider.notifier)
        .update(const <Map<String, dynamic>>[]);
    clearInstalledAppIconCache();
  }

  void _trimRuntimeStartMemory(String reason) {
    final cache = PaintingBinding.instance.imageCache;
    final imageBytesBefore = cache.currentSizeBytes;
    final imageEntriesBefore = cache.currentSize;

    // Installed-app metadata and the bounded icon cache are reused by split
    // routing. Clearing them every time a VPN runtime starts made every visit
    // to routing re-query PackageManager and re-decode icons on the UI path.
    // Keep that small bounded cache; actual Android memory pressure still
    // clears it through _runMemoryPressureCleanup.
    cache.clear();
    cache.clearLiveImages();
    _configureImageCacheForAndroid();

    if (imageBytesBefore > 0 || imageEntriesBefore > 0) {
      AppLogStore.info(
        'memory cleanup',
        'reason=$reason imageBytesBefore=$imageBytesBefore '
            'imageEntriesBefore=$imageEntriesBefore '
            'installedAppsRetained=${_installedAppsCache.length}',
      );
    }
  }

  Future<void> _showGeneralSettingsPage() async {
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    await navigator.push(
      MaterialPageRoute<void>(
        builder: (context) => SettingsGeneralPage(
          currentLocaleCode: _locale?.languageCode ?? 'system',
          currentThemePreference: _themePreference,
          currentAccentColorHex: _accentColorHex,
          dynamicLightScheme: _dynamicLightScheme,
          onLocaleChanged: _setLocale,
          onThemePreferenceChanged: _setThemePreference,
          currentHapticEnabled: _hapticEnabled,
          currentStatusNotificationEnabled: _statusNotificationEnabled,
          currentNotificationTrafficDisplayMode:
              _notificationTrafficDisplayMode,
          currentNotificationTrafficRefreshSeconds:
              _notificationTrafficRefreshSeconds,
          currentHideServerIp: _hideServerIp,
          currentHideProxyChains: _settings.hideProxyChains,
          onHideProxyChainsChanged: (value) =>
              _applySettingsChange(() => _settings.setHideProxyChains(value)),
          currentSendHwidToProviders: _settings.sendHwidToProviders,
          currentAutoConnectOnLaunch: _settings.autoConnectOnLaunch,
          currentHomeNavigationMode: _settings.homeNavigationMode,
          currentBottomNavigationStyle: _settings.bottomNavigationStyle,
          onBottomNavigationStyleChanged:
              defaultTargetPlatform == TargetPlatform.android
              ? _setBottomNavigationStyle
              : null,
          onHomeNavigationModeChanged:
              defaultTargetPlatform == TargetPlatform.android
              ? _setHomeNavigationMode
              : null,
          onAutoConnectOnLaunchChanged: _setAutoConnectOnLaunch,
          networkServerSettingsPage: Platform.isAndroid
              ? (_) => SettingsNetworkServersPage(
                  loadProfile: _loadNetworkServerProfile,
                  capabilities: _latencyCoordinator.capabilities,
                )
              : null,
          showQuickSettingsTileAction: Platform.isAndroid,
          showBatteryOptimizationSettings: Platform.isAndroid,
          onAddQuickSettingsTile: () =>
              unawaited(_requestAddQuickSettingsTile()),
          onSendHwidToProvidersChanged: (value) {
            _applySettingsChange(() => _settings.setSendHwidToProviders(value));
            unawaited(() async {
              try {
                await SubscriptionBackgroundUpdates.invalidatePlan();
                await SubscriptionBackgroundUpdates.configure(
                  await SubscriptionStore.getAllMetadataInBackground(),
                );
              } catch (error) {
                AppLogStore.warning(
                  'subscription refresh',
                  'Failed to synchronize background privacy settings: $error',
                );
              }
            }());
          },
          onAccentColorChanged: _setAccentColor,
          onHapticChanged: _setHapticEnabled,
          onStatusNotificationChanged: _setStatusNotificationEnabled,
          onNotificationTrafficDisplayModeChanged:
              _setNotificationTrafficDisplayMode,
          onNotificationTrafficRefreshSecondsChanged:
              _setNotificationTrafficRefreshSeconds,
          onHideServerIpChanged: _setHideServerIp,
        ),
      ),
    );
  }

  Future<Subscription?> _loadNetworkServerProfile() async {
    if (!await _ensureActiveSubscriptionHydratedForRuntime() || !mounted) {
      return null;
    }
    return _eligibleSubscription(_activeSubscription);
  }

  Future<void> _showInboundSettingsPage() async {
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    await navigator.push(
      MaterialPageRoute<void>(
        builder: (context) => SettingsInboundPage(
          currentVpnInboundEnabled: _vpnInboundEnabled,
          currentVpnMtu: _vpnMtu,
          currentVpnStrictRoute: _vpnStrictRoute,
          currentVpnEnableIpv6: _vpnEnableIpv6,
          currentVpnTunImplementation: _vpnTunImplementation,
          currentProxyInboundEnabled: _proxyInboundEnabled,
          currentProxyAllowLan: _proxyAllowLan,
          currentProxyMixedListen: _proxyMixedListen,
          currentProxyMixedPort: _proxyMixedPort,
          currentProxyUsername: _proxyUsername,
          currentProxyPassword: _proxyPassword,
          onVpnMtuChanged: _setVpnMtu,
          onVpnStrictRouteChanged: _setVpnStrictRoute,
          onVpnEnableIpv6Changed: _setVpnEnableIpv6,
          onVpnTunImplementationChanged: _setVpnTunImplementation,
          onProxyInboundEnabledChanged: _setProxyInboundEnabled,
          onProxyAllowLanChanged: _setProxyAllowLan,
          onProxyMixedPortChanged: _setProxyMixedPort,
          onConnectionModeChanged: _setInboundConnectionMode,
          onProxyUsernameChanged: _setProxyUsername,
          onProxyPasswordChanged: _setProxyPassword,
        ),
      ),
    );
  }

  Future<void> _showDnsSettingsPage() async {
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    await navigator.push(
      MaterialPageRoute<void>(builder: (context) => const SettingsDnsPage()),
    );
  }

  Future<void> _runSettingsBackupAction(SettingsBackupAction action) async {
    if (_settingsBackupOperationInFlight) return;
    final navigator = _navigatorKey.currentState;
    final store = _store;
    if (navigator == null || store == null) return;
    _settingsBackupOperationInFlight = true;
    try {
      await _refreshAppVersionInfo();
      if (!mounted) return;
      final actions = SettingsBackupActions(
        store: store,
        settingsState: _currentSettingsState(),
        clientVersion: _clientVersionLabel,
        loadSubscriptions: SubscriptionStore.getAllInBackground,
        onImportSettings: _applyImportedSettingsState,
        onImportSubscriptions: _importBackupSubscriptions,
      );
      await actions.run(navigator.context, action);
    } finally {
      _settingsBackupOperationInFlight = false;
    }
  }

  Future<void> _resetSettingsToDefaults() async {
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    final defaults = AppSettingsController()
        .toState(
          onboardingCompleted: _onboardingCompleted,
          acceptedLegalVersion: _acceptedLegalVersion,
          acceptedLegalAtMillis: _acceptedLegalAtMillis,
          activeProfileId: _activeProfileId,
          selectedProxyTag: _selectedProxyTag,
        )
        .copyWith(
          splitRoutingSchemaVersion: _settings.splitRoutingSchemaVersion,
          splitRoutingResetPending: _settings.splitRoutingResetPending,
        );
    await _applySettingsState(
      defaults,
      configReason: 'settings reset to defaults',
    );
    if (!mounted) return;
    AppNotice.show(
      navigator.context,
      AppLocalizations.of(navigator.context).settingsResetSuccess,
      tone: AppNoticeTone.success,
    );
  }

  Future<void> _showUpdateSettingsPage() async {
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    await _refreshAppVersionInfo();
    await navigator.push(
      MaterialPageRoute<void>(
        builder: (context) => SettingsUpdatePage(
          currentVersion: _clientVersionLabel,
          installMode: _updateInstallMode,
          updateChannel: _updateChannel,
          onInstallModeChanged: _setUpdateInstallMode,
          onUpdateChannelChanged: _setUpdateChannel,
        ),
      ),
    );
  }

  Future<void> _showChangelogPage() async {
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    await navigator.push(
      MaterialPageRoute<void>(
        builder: (context) => ChangelogPage(
          currentVersion: _clientVersionLabel,
          changelog: _appUpdateService.changelog,
          onCheckUpdates: () async {
            await _refreshAppVersionInfo();
            return _appUpdateService.checkForUpdates(
              currentVersion: _clientVersionLabel,
              currentBuildNumber: _clientVersionCode,
              manual: true,
              channel: _updateChannel,
            );
          },
          onOpenUpdates: _showUpdateSettingsPage,
        ),
      ),
    );
  }

  Future<void> _showSubscriptionsSettingsPage() async {
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    await navigator.push(
      MaterialPageRoute<void>(
        builder: (context) => SettingsSubscriptionsPage(
          currentConfig: UrlTestConfig(
            url: _urlTestUrl,
            intervalSeconds: _urlTestIntervalSeconds,
            timeoutSeconds: _urlTestTimeoutSeconds,
            concurrency: _urlTestConcurrency,
            unavailableCheckIntervalSeconds:
                _urlTestUnavailableCheckIntervalSeconds,
          ),
          currentLocationLookupLimit: _locationLookupLimit,
          currentLocationLookupTimeoutSeconds: _locationLookupTimeoutSeconds,
          currentLocationLookupConcurrency: _locationLookupConcurrency,
          autoCheckServers: _autoCheckServers,
          onAutoCheckServersChanged: _setAutoCheckServers,
          onChanged: (value) async {
            _setUrlTestUrl(value.url ?? '');
            _setUrlTestIntervalSeconds(value.intervalSeconds ?? 180);
            _setUrlTestTimeoutSeconds(value.timeoutSeconds ?? 15);
            _setUrlTestConcurrency(value.concurrency ?? 30);
            _setUrlTestUnavailableCheckIntervalSeconds(
              value.unavailableCheckIntervalSeconds ?? 5,
            );
          },
          onLocationLookupLimitChanged: _setLocationLookupLimit,
          onLocationLookupTimeoutSecondsChanged:
              _setLocationLookupTimeoutSeconds,
          onLocationLookupConcurrencyChanged: _setLocationLookupConcurrency,
        ),
      ),
    );
  }

  Future<void> _showAboutSettingsPage() async {
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    await _refreshAppVersionInfo();
    await navigator.push(
      MaterialPageRoute<void>(
        builder: (context) => SettingsAboutPage(
          versionLabel: _clientVersionLabel,
          onShowOnboarding: _resetOnboarding,
          updateInstallMode: _updateInstallMode,
          updateChannel: _updateChannel,
          onUpdateInstallModeChanged: _setUpdateInstallMode,
          onUpdateChannelChanged: _setUpdateChannel,
          readCoreIntegrationDiagnostics: _readCoreIntegrationDiagnostics,
        ),
      ),
    );
  }

  CoreIntegrationDiagnosticsSnapshot _readCoreIntegrationDiagnostics() {
    final result = _configCoordinator.lastApplyResult;
    return CoreIntegrationDiagnosticsSnapshot(
      applyStatus: result.status.name,
      applyReason: result.reason,
      applyError: result.error,
      configGeneration: result.generation,
      configRuntimeGeneration: result.runtimeGeneration,
      configSchemaVersion: currentCoreConfigSchemaVersion,
      settingsApplyPending:
          _pendingSettingsConfigApplyGeneration != 0 ||
          (_settingsConfigApplyTimer?.isActive ?? false),
      lastApplyAtMillis: _configCoordinator.lastApplyAtMillis,
    );
  }

  void _setBlockLeaks(bool value) {
    _applySettingsChange(() => _settings.setBlockLeaks(value));
  }

  void _setAdBlockEnabled(bool value) {
    _applySettingsChange(() => _settings.setAdBlockEnabled(value));
  }

  Future<AdBlockRuleSetStatus> _downloadAdBlockRuleSet() async {
    final status = await AdBlockRuleSetService.instance.downloadLatest();
    if (!mounted) {
      return status;
    }
    ref.read(adBlockStatusProvider.notifier).update(status);
    if (_adBlockEnabled) {
      final result = await _configCoordinator.emitCurrentConfigLogAsync(
        'adblock rule-set updated',
        restartRuntime: true,
        applyWhenNativeRunning: true,
        refreshCachedConfig: true,
      );
      if (mounted && result.status == SingboxConfigApplyStatus.failed) {
        throw StateError('Could not apply the ad-blocking list to the VPN');
      }
    }
    return status;
  }

  Future<AdBlockRuleSetStatus> _deleteAdBlockRuleSet() async {
    if (!mounted) {
      return const AdBlockRuleSetStatus.unavailable();
    }
    if (_adBlockEnabled) {
      final previous = _lastAppliedSettingsState ?? _currentSettingsState();
      final change = ref
          .read(appSettingsProvider.notifier)
          .mutate((controller) => controller.setAdBlockEnabled(false));
      final generation = _beginSettingsConfigTransaction(change);
      final applied = await _runSettingsConfigTransaction(
        change: change,
        previousState: previous,
        generation: generation,
      );
      if (!applied ||
          !mounted ||
          generation != _settingsConfigApplyGeneration) {
        throw StateError(
          'Could not disable ad blocking before removing the list',
        );
      }
    }
    final status = await AdBlockRuleSetService.instance.deleteRuleSet();
    if (mounted) ref.read(adBlockStatusProvider.notifier).update(status);
    return status;
  }

  void _setTrafficRulePreset(TrafficRulePreset value) {
    _applySettingsChange(() => _settings.setTrafficRulePreset(value));
  }

  void _setTrafficRuleOverrides(List<TrafficRuleOverride> value) {
    _applySettingsChange(() => _settings.setTrafficRuleOverrides(value));
  }

  Future<TrafficRoutePreview> _inspectTrafficRoute(String target) async {
    if (!await _ensureActiveSubscriptionHydratedForRuntime() || !mounted) {
      throw StateError('Routing configuration is unavailable');
    }
    final build = await _configCoordinator.buildRoutingPreviewConfig();
    return compute(_inspectCompiledTrafficRoute, (
      target: target,
      config: build.plan.config,
      customRouteRules: build.plan.trafficRuleOverridesByRouteIndex,
      customDnsRules: build.plan.trafficRuleOverridesByDnsIndex,
    ));
  }

  Future<RussiaRouteDataStatus> _installRussiaRouteData() async {
    final status = await _russiaRouteDataService.ensureUpdated(force: true);
    await _applyTrafficRuleDataStatus(status);
    return status;
  }

  Future<void> _ensureBundledRussiaRules() async {
    try {
      final status = await _russiaRouteDataService.ensureBundledInstalled();
      if (!mounted ||
          !_russiaRouteDataStatus.needsBundledInstall ||
          !status.available) {
        return;
      }
      setState(() {
        _russiaRouteDataStatus = status;
        ref.read(russiaRouteDataStatusProvider.notifier).update(status);
      });
    } catch (error) {
      AppLogStore.warning(
        'routing',
        'Bundled route data preparation failed: ${error.runtimeType}',
      );
    }
  }

  Future<RussiaRouteDataStatus> _prepareTrafficRuleData(
    TrafficRulePreset preset,
  ) async {
    final bundles = _trafficRuleBundles(preset);
    final status = bundles.isEmpty
        ? await _russiaRouteDataService.ensureBundledInstalled()
        : await _russiaRouteDataService.ensureUpdated(
            force: true,
            bundles: bundles,
          );
    await _applyTrafficRuleDataStatus(status);
    return status;
  }

  Future<void> _applyTrafficRuleDataStatus(RussiaRouteDataStatus status) async {
    if (!mounted) return;
    final previous = _russiaRouteDataStatus;
    final activeBundles = _trafficRuleBundles(_trafficRulePreset);
    String? effectiveRevision(
      RussiaRouteDataStatus data,
      RussiaRouteBundle bundle,
    ) {
      if (bundle == RussiaRouteBundle.curatedDirect && !data.available) {
        return null;
      }
      final state = data.bundleStatus(bundle);
      return state.available ? state.revision : null;
    }

    final activeRulesChanged = activeBundles.any(
      (bundle) =>
          effectiveRevision(previous, bundle) !=
          effectiveRevision(status, bundle),
    );
    setState(() {
      _russiaRouteDataStatus = status;
      ref.read(russiaRouteDataStatusProvider.notifier).update(status);
    });
    if (activeRulesChanged) {
      final result = await _configCoordinator.emitCurrentConfigLogAsync(
        'traffic rule data prepared',
        restartRuntime: true,
        applyWhenNativeRunning: true,
        refreshCachedConfig: true,
      );
      if (mounted &&
          result.status == SingboxConfigApplyStatus.failed &&
          identical(_russiaRouteDataStatus, status)) {
        setState(() {
          _russiaRouteDataStatus = previous;
          ref.read(russiaRouteDataStatusProvider.notifier).update(previous);
        });
        throw StateError('Could not apply routing data to the VPN');
      }
    }
  }

  Set<RussiaRouteBundle> _trafficRuleBundles(TrafficRulePreset preset) =>
      switch (preset) {
        TrafficRulePreset.none => const {},
        TrafficRulePreset.russianServicesDirect => const {
          RussiaRouteBundle.runetFreedom,
          RussiaRouteBundle.curatedDirect,
        },
        TrafficRulePreset.aiViaVpn => const {RussiaRouteBundle.ai},
        TrafficRulePreset.socialViaVpn => const {RussiaRouteBundle.social},
      };

  void _setBypassLocalNetwork(bool value) {
    _applySettingsChange(() => _settings.setBypassLocalNetwork(value));
  }

  void _setSplitRoutingMode(SplitRoutingMode value) {
    if (_splitRoutingTemporarilyDisabled) {
      _applySettingsChange(
        () => _settings.setSplitRoutingMode(SplitRoutingMode.disabled),
      );
      return;
    }
    _applySettingsChange(() => _settings.setSplitRoutingMode(value));
  }

  Future<bool> _applySplitRoutingSettings(
    SplitRoutingMode mode,
    List<String> included,
    List<String> excluded,
  ) async {
    if (_splitRoutingResetSession.pending) return false;
    final previous = _lastAppliedSettingsState ?? _currentSettingsState();
    late AppSettingsChange change;
    setState(() {
      change = ref
          .read(appSettingsProvider.notifier)
          .mutate(
            (controller) => controller.setSplitRoutingSettings(
              mode: mode,
              included: included,
              excluded: excluded,
            ),
          );
    });
    if (!change.changed) {
      // Retry a previous persistence failure even if runtime settings already
      // match the draft. Equality alone is not proof of a completed apply.
      await _persistState();
      return true;
    }
    if (change.configReason == null) {
      try {
        await _persistState();
      } catch (_) {
        if (mounted) {
          ref.read(appSettingsProvider.notifier).hydrate(previous);
        }
        rethrow;
      }
      _lastAppliedSettingsState = _currentSettingsState();
      return true;
    }
    final generation = _beginSettingsConfigTransaction(change);
    final applied = await _runSettingsConfigTransaction(
      change: change,
      previousState: previous,
      generation: generation,
    );
    return applied &&
        mounted &&
        generation == _settingsConfigApplyGeneration &&
        _settings.splitRoutingMode == mode &&
        listEquals(
          _settings.splitRoutingIncludedPackages,
          normalizeSplitRoutingPackages(included),
        ) &&
        listEquals(
          _settings.splitRoutingExcludedPackages,
          normalizeSplitRoutingPackages(excluded),
        );
  }

  void _setSplitRoutingPackages(List<String> value) {
    if (_splitRoutingTemporarilyDisabled) {
      _applySettingsChange(
        () => _settings.setSplitRoutingPackages(const <String>[]),
      );
      return;
    }
    _applySettingsChange(() => _settings.setSplitRoutingPackages(value));
  }

  void _setSingBoxLogLevel(String value) {
    var changed = false;
    _applySettingsChange(() {
      final change = _settings.setSingBoxLogLevel(value);
      changed = change.changed;
      return change;
    });
    if (changed) {
      unawaited(_applySingBoxLogLevelChange());
    }
  }

  bool _shouldRecordSingBoxLog(String level) {
    final normalized = level.trim().toLowerCase();
    const priorities = <String, int>{
      'trace': 0,
      'debug': 1,
      'info': 2,
      'warn': 3,
      'warning': 3,
      'error': 4,
      'fatal': 5,
      'panic': 6,
    };
    final current = priorities[_singBoxLogLevel] ?? 2;
    final incoming = priorities[normalized] ?? 2;
    return incoming >= current;
  }

  Future<void> _applySingBoxLogLevelChange() async {
    await _persistState();
    await _configCoordinator.emitCurrentConfigLogAsync(
      'sing-box log level changed',
      restartRuntime: true,
      applyWhenNativeRunning: true,
    );
  }

  void _setExperimentalTcpFastOpen(bool value) {
    _applySettingsChange(() => _settings.setExperimentalTcpFastOpen(value));
  }

  void _setExperimentalTcpMultiPath(bool value) {
    _applySettingsChange(() => _settings.setExperimentalTcpMultiPath(value));
  }

  void _setExperimentalInterruptExistingConnections(bool value) {
    _applySettingsChange(
      () => _settings.setExperimentalInterruptExistingConnections(value),
    );
  }

  void _setExperimentalUrlTestStrictTolerance(bool value) {
    _applySettingsChange(
      () => _settings.setExperimentalUrlTestStrictTolerance(value),
    );
  }

  void _setExperimentalFakeIpEnabled(bool value) {
    _applySettingsChange(() => _settings.setExperimentalFakeIpEnabled(value));
  }

  void _setTlsFragmentationMode(TlsFragmentationMode value) {
    _applySettingsChange(() => _settings.setTlsFragmentationMode(value));
  }

  Future<void> _showRoutingSettingsPage() async {
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    unawaited(() async {
      try {
        await _warmInstalledApps();
      } catch (error) {
        AppLogStore.warning('split routing', 'app list preload failed: $error');
      }
    }());
    try {
      await navigator.push(
        MaterialPageRoute<void>(
          builder: (context) => const SettingsRoutingPage(),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _proxyPanelResetGeneration++);
      }
    }
  }

  Future<void> _showExperimentalSettingsPage() async {
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    await navigator.push(
      MaterialPageRoute<void>(
        builder: (context) => const SettingsExperimentalPage(),
      ),
    );
  }

  Future<void> _showCoreSettingsPage() async {
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    await _ensureActiveSubscriptionHydratedForRuntime();
    if (!mounted || !navigator.mounted) return;
    await navigator.push(
      MaterialPageRoute<void>(
        builder: (context) => SettingsCorePage(
          settings: _settings.coreSettings,
          vpnInboundEnabled: _settings.vpnInboundEnabled,
          noticeAcknowledged: _settings.coreSettingsNoticeAcknowledged,
          subscription: _activeSubscription,
          onAcknowledgeNotice: () async {
            _applySettingsChange(_settings.acknowledgeCoreSettingsNotice);
            _lastAppliedSettingsState =
                (_lastAppliedSettingsState ?? _currentSettingsState()).copyWith(
                  coreSettingsNoticeAcknowledged: true,
                );
            await _persistState();
          },
          onApply: (value) async {
            if (_connectionBusy || _pendingSettingsConfigApplyGeneration != 0) {
              return false;
            }
            return _applySettingsState(
              _currentSettingsState().copyWith(coreSettings: value),
              configReason: 'core settings changed',
            );
          },
        ),
      ),
    );
  }

  Future<void> _showSecuritySettingsPage() async {
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    await navigator.push(
      MaterialPageRoute<void>(
        builder: (context) => const SettingsSecurityPage(),
      ),
    );
  }

  Future<void> _showLogsPage() async {
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    await navigator.push(
      MaterialPageRoute<void>(builder: (_) => const SettingsLogsPage()),
    );
  }

  Future<void> _showSpeedTestPage() async {
    await _navigatorKey.currentState?.push(
      MaterialPageRoute<void>(
        builder: (_) =>
            SettingsSpeedTestPage(connection: _serverConnectionInfo),
      ),
    );
  }

  Future<void> _runUrlTest({bool haptic = true}) async {
    if (!_foregroundLifecycleActive) {
      return;
    }
    if (_urlTestInFlightNotifier.value ||
        _latencyCoordinator.kind == LatencySessionKind.full) {
      if (haptic) {
        _haptic();
      }
      AppLogStore.debug('latency', 'active URLTest cancelled by user');
      _groupUrlTestScheduler.cancel();
      _urlTestInFlightNotifier.value = false;
      _urlTestCancelled = true;
      _latencyCoordinator.cancel();
      if (!_connected) ++_offlineStartGeneration;
      _offlineUrlTestRequests.cancelPending();
      final offlineSession = _offlineUrlTestSession;
      if (offlineSession != null && !offlineSession.isTerminal) {
        offlineSession.cancel();
        if (_offlineProbeRunning) {
          unawaited(
            _stopOfflineProbe().catchError((Object error) {
              AppLogStore.warning('latency', 'probe cancel failed: $error');
            }),
          );
        }
      }
      _updateUrlTestProgress(
        isRunning: false,
        isCancelled: true,
        resetCounter: false,
      );
      if (offlineSession != null) _publishOfflineUrlTestProgress();
      return;
    }
    if (haptic) {
      _haptic();
    }
    _urlTestCancelled = false;
    _groupUrlTestScheduler.cancel();
    if (!_connected) {
      if (_automaticSubscriptionApplyInFlight) return;
      await _startOfflineUrlTest();
      return;
    }
    if (!await _prepareManualUrlTest('manual')) return;
    if (_offlineUrlTestSession?.isTerminal == true) {
      _offlineUrlTestSession = null;
      _offlineProbeConfig = null;
    }
    _recordUrlTestRejections(
      _runtimeRecovery.urlTestRejections,
      _userVisibleServerTags(),
    );
    await _latencyCoordinator.runFull(reason: 'manual');
  }

  Future<bool> _prepareManualUrlTest(String reason) async {
    final startupCore = _startupCoreReady;
    if (startupCore != null) {
      final capabilities = await startupCore;
      if (!mounted || !capabilities.isCompatible) return false;
    }
    if (!mounted ||
        !_connected ||
        !_foregroundLifecycleActive ||
        _manualUrlTestPreparing ||
        _automaticSubscriptionApplyInFlight) {
      AppLogStore.debug('latency', 'manual URLTest deferred reason=$reason');
      return false;
    }
    _manualUrlTestPreparing = true;
    try {
      _groupUrlTestScheduler.cancel();
      if ((reason != 'manual_row' &&
              _latencyCoordinator.kind == LatencySessionKind.targeted) ||
          (!_latencyCoordinator.isRunning &&
              !_latencyCoordinator.canStartSession)) {
        await _latencyCoordinator.cancelAndWait();
      }
      if (!await _ensureActiveSubscriptionHydratedForRuntime()) return false;
      // A matching group snapshot is needed for diagnostics, not for URLTest.
      // A no-data row can be tested before the first group snapshot arrives.
      final ready =
          _runtimeOperations.urlTestReady ||
          await _runtimeOperations.refreshUrlTestReadiness(
            () => _networkInterfaceUsable(reason: '${reason}_ready'),
          );
      if (!mounted || !_connected || !_foregroundLifecycleActive) return false;
      if (!ready ||
          _automaticSubscriptionApplyInFlight ||
          (!_latencyCoordinator.isRunning &&
              !_latencyCoordinator.canStartSession)) {
        AppLogStore.warning(
          'latency',
          'manual URLTest unavailable reason=$reason networkReady=$ready',
        );
        final context = _navigatorKey.currentContext;
        _showAppSnackBar(
          context == null || !context.mounted
              ? 'The connection is still getting ready. Try checking again in a few seconds.'
              : AppLocalizations.of(context).urlTestNotReadyMessage,
        );
        return false;
      }
      return true;
    } finally {
      _manualUrlTestPreparing = false;
    }
  }

  Future<void> _startOfflineUrlTest({
    Set<String>? requestedTags,
    bool extendRows = false,
  }) {
    final rows = extendRows && requestedTags != null
        ? OfflineUrlTestRowBatch(requestedTags)
        : null;
    final subscriptionId = _activeSubscription?.id;
    final revision = _activeSubscription?.payloadRevision;
    final epoch = _physicalNetworkEpoch;
    final selection = _proxySelection.generation;
    bool current() =>
        mounted &&
        !_connected &&
        !_runtimeTransitionInProgress &&
        !_runtimeDesiredByUser &&
        _foregroundLifecycleActive &&
        !_automaticSubscriptionApplyInFlight &&
        _activeSubscription?.id == subscriptionId &&
        _activeSubscription?.payloadRevision == revision &&
        _physicalNetworkEpoch == epoch &&
        _proxySelection.generation == selection;
    return _offlineUrlTestRequests.run(
      tags: requestedTags,
      isCurrent: current,
      extend: rows == null
          ? null
          : (tags) {
              if (!rows.add(tags)) return false;
              scheduleMicrotask(() {
                if (current()) {
                  _publishProxyRuntimeVisualStatesForUrlTestTags(tags);
                }
              });
              return true;
            },
      execute: () => _executeOfflineUrlTest(
        requestedTags: rows?.tags ?? requestedTags,
        isCurrent: current,
        rows: rows,
      ),
    );
  }

  Future<void> _executeOfflineUrlTest({
    Set<String>? requestedTags,
    required bool Function() isCurrent,
    OfflineUrlTestRowBatch? rows,
  }) async {
    final generation = ++_offlineStartGeneration;
    _offlineUrlTestPreparingGeneration = generation;
    _urlTestInFlightNotifier.value = true;
    scheduleMicrotask(() {
      if (mounted &&
          generation == _offlineStartGeneration &&
          _offlineUrlTestPreparing) {
        _publishProxyRuntimeVisualStatesForUrlTestTags(
          requestedTags ?? _userVisibleServerTags(),
        );
      }
    });
    try {
      if (_offlineProbeRunning && _offlineUrlTestSession?.isTerminal == true) {
        await _stopOfflineProbe();
      }
      final capabilities = await _refreshCoreCapabilities();
      if (!capabilities.supportsUrlTestHandoff) {
        throw StateError(
          'This libbox does not support offline URLTest handoff',
        );
      }
      final probe = await _configCoordinator.buildProbeConfig(
        checkConfig: _singboxRuntime.checkConfig,
        isCurrent: () => generation == _offlineStartGeneration && isCurrent(),
      );
      if (!mounted || generation != _offlineStartGeneration || !isCurrent()) {
        return;
      }
      if (probe == null) {
        throw StateError('Subscription changed during probe build');
      }
      final visible = _userVisibleServerTags();
      final allowedChains = rows == null
          ? requestedTags?.where(_isProxyChainTag).toSet() ?? const <String>{}
          : _activeSubscription?.proxyChains
                    .map((chain) => chain.tag)
                    .toSet() ??
                const <String>{};
      final eligibleTags = probe.build.plan.urlTestOutboundTags
          .where((tag) => visible.contains(tag) || allowedChains.contains(tag))
          .toSet();
      final tags = requestedTags == null
          ? eligibleTags.intersection(visible)
          : eligibleTags.intersection(requestedTags);
      final rejected = _recordUrlTestRejections(
        probe.invalidOutbounds,
        requestedTags ?? visible,
        showReason: requestedTags != null,
      );
      if (tags.isEmpty && rejected.isEmpty) {
        throw StateError('No checkable servers in this profile');
      }
      final previous = _offlineUrlTestSession;
      final priorResults =
          previous != null &&
              previous.fingerprint == probe.probeFingerprint &&
              previous.physicalNetworkEpoch == _physicalNetworkEpoch
          ? previous.latestResults
          : const <String, bool>{};
      final session = OfflineUrlTestSession(
        id: 'manual-${DateTime.now().microsecondsSinceEpoch}-${++_offlineSessionSequence}',
        fingerprint: probe.probeFingerprint,
        physicalNetworkEpoch: _physicalNetworkEpoch,
        tags: {...tags, ...rejected},
        isUserSweep: requestedTags == null,
        visibleTags: visible,
        initialResults: {
          for (final tag in visible)
            if ((priorResults[tag] ?? _urlTestProgressResultForTag(tag))
                case final bool available)
              tag: available,
        },
      );
      _offlineUrlTestSession = session;
      _offlineUrlTestPreparingGeneration = null;
      _offlineProbeConfig = probe;
      void completeRejected(Iterable<String> tags) {
        for (final tag in tags) {
          session.accept(
            tag: tag,
            delayMillis: 0,
            available: false,
            logicalSessionId: session.id,
            physicalNetworkEpoch: session.physicalNetworkEpoch,
          );
        }
      }

      completeRejected(rejected);
      if (tags.isEmpty) {
        _offlineProbeConfig = null;
        _publishOfflineUrlTestProgress();
        return;
      }
      final rowChecks = <Future<void>>[];
      void checkRows(Set<String> tags) {
        for (final tag in tags) {
          rowChecks.add(
            _latencyCoordinator
                .runTarget(
                  targetOutboundTag: tag,
                  reason: 'manual_row',
                  logicalSessionId: session.id,
                  physicalNetworkEpoch: session.physicalNetworkEpoch,
                )
                .then((_) {
                  if (_latencyErrors[tag] case final String error
                      when mounted &&
                          generation == _offlineStartGeneration &&
                          session.measurements[tag]?.available == false) {
                    _showAppSnackBar(error);
                  }
                }),
          );
        }
      }

      if (rows != null && capabilities.supportsTargetedUrlTest) {
        rows.onAdditionalTags = (tags) {
          final checkable = tags.intersection(eligibleTags);
          final rejected = tags.intersection(
            probe.invalidOutbounds.keys.toSet(),
          );
          if (session.isTerminal ||
              checkable.length + rejected.length != tags.length) {
            return false;
          }
          _recordUrlTestRejections(
            probe.invalidOutbounds,
            rejected,
            showReason: true,
          );
          session.addTags(tags);
          completeRejected(rejected);
          _publishOfflineUrlTestProgress();
          if (session.phase == OfflineUrlTestPhase.runningOffline) {
            checkRows(checkable);
          }
          return true;
        };
      } else {
        rows?.close();
      }
      _publishOfflineUrlTestProgress();
      _offlineProbeStartError = null;
      await _singboxRuntime.startProbe(probe.build.configJson);
      // The start RPC only acknowledges dispatch. From this point onward the
      // probe owns the native service even while readiness is still pending.
      _offlineProbeRunning = true;
      if (!mounted || generation != _offlineStartGeneration) {
        await _stopOfflineProbe();
        return;
      }
      if (!await _awaitRuntimeMode('probe', generation)) {
        throw StateError('Probe runtime did not become ready');
      }
      session.runOffline();
      _publishOfflineUrlTestProgress();
      if (rows != null && capabilities.supportsTargetedUrlTest) {
        checkRows(session.pendingTags);
        var joined = 0;
        while (joined < rowChecks.length) {
          final pending = rowChecks.sublist(joined);
          joined = rowChecks.length;
          await Future.wait(pending);
        }
        rows.close();
        if (generation == _offlineStartGeneration) {
          await _finishLogicalUrlTest(session, completed: session.isTerminal);
        }
      } else {
        await _runLogicalUrlTest(session, tags);
      }
    } catch (error, stackTrace) {
      AppLogStore.error(
        'latency',
        'offline URLTest failed: $error\n$stackTrace',
      );
      final session = _offlineUrlTestSession;
      if (session != null &&
          !session.isTerminal &&
          session.phase != OfflineUrlTestPhase.pausingForVpn) {
        session.fail(error.toString());
      }
      _publishOfflineUrlTestProgress();
      if (mounted && generation == _offlineStartGeneration) {
        _showAppSnackBar('Проверка серверов не запустилась: $error');
      }
      if (_offlineProbeRunning) await _stopOfflineProbe();
    } finally {
      rows?.close();
      if (_offlineUrlTestPreparingGeneration == generation) {
        _offlineUrlTestPreparingGeneration = null;
      }
      if (mounted) {
        _publishProxyRuntimeVisualStatesForUrlTestTags(
          requestedTags ?? _userVisibleServerTags(),
        );
      }
      if (generation == _offlineStartGeneration &&
          !_latencyCoordinator.isRunning) {
        _offlineProbeStartError = null;
        _urlTestInFlightNotifier.value =
            _offlineUrlTestSession?.isTerminal == false;
      }
    }
  }

  Future<bool> _awaitRuntimeMode(String mode, int generation) async {
    for (var attempt = 0; attempt < 100; attempt++) {
      if (!mounted || generation != _offlineStartGeneration) return false;
      if (_offlineProbeStartError case final String error
          when mode == 'probe') {
        throw StateError(error);
      }
      final status = await _singboxRuntime.status();
      if (status['running'] == true && status['mode'] == mode) {
        final nativeGeneration =
            (status['runtimeGeneration'] as num?)?.toInt() ?? 0;
        _updateNativeRuntimeState(
          running: true,
          nativeRuntimeGeneration: nativeGeneration,
        );
        if (mode == 'probe') {
          _offlineProbeRuntimeGeneration = nativeGeneration;
        }
        if (mode != 'probe') return true;
        if (await _runtimeOperations.refreshUrlTestReadiness(
          () => _networkInterfaceUsable(reason: 'offline_probe_ready'),
        )) {
          return true;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return false;
  }

  Future<void> _runLogicalUrlTest(
    OfflineUrlTestSession session,
    Set<String> tags,
  ) async {
    if (tags.isEmpty) {
      _publishOfflineUrlTestProgress();
      return;
    }
    final completed = await _latencyCoordinator.runFull(
      reason: session.isUserSweep ? 'offline_manual' : 'manual_offline_row',
      includeOutboundTags: tags.toList(growable: false),
      logicalSessionId: session.id,
      physicalNetworkEpoch: session.physicalNetworkEpoch,
    );
    await _finishLogicalUrlTest(session, completed: completed);
  }

  Future<void> _finishLogicalUrlTest(
    OfflineUrlTestSession session, {
    required bool completed,
  }) async {
    if (!mounted ||
        _offlineUrlTestSession != session ||
        session.phase == OfflineUrlTestPhase.pausingForVpn ||
        session.phase == OfflineUrlTestPhase.preparing) {
      return;
    }
    if (session.isTerminal) {
      if (_offlineProbeRunning) await _stopOfflineProbe();
      return;
    }
    if (session.pendingTags.isNotEmpty) {
      session.fail(
        completed ? 'incomplete_result_stream' : 'native_check_failed',
      );
    }
    _publishOfflineUrlTestProgress();
    if (_offlineProbeRunning) await _stopOfflineProbe();
  }

  Future<void> _stopOfflineProbe({bool retainConfig = false}) async {
    try {
      await _singboxRuntime.stopProbe();
      _offlineProbeRunning = false;
      if (!retainConfig) _offlineProbeConfig = null;
      if (mounted) _startSubscriptionAutoRefresh();
    } catch (error) {
      AppLogStore.warning('latency', 'probe stop not confirmed: $error');
      rethrow;
    }
  }

  Future<bool> _cancelOfflineProbeForConfigChange(String reason) async {
    _offlineUrlTestRequests.cancelPending();
    ++_offlineStartGeneration;
    final session = _offlineUrlTestSession;
    session?.fail(reason);
    _publishOfflineUrlTestProgress();
    await _latencyCoordinator.cancelAndWait();
    if (!_offlineProbeRunning) return true;
    try {
      await _stopOfflineProbe();
      return true;
    } catch (error) {
      if (mounted) _showAppSnackBar('Проверка ещё завершается: $error');
      return false;
    }
  }

  void _publishOfflineUrlTestProgress() {
    final session = _offlineUrlTestSession;
    if (session == null) return;
    // Retain the logical session for automatic-check suppression, but it must
    // not overwrite newer VPN/targeted measurements after completion.
    if (session.isTerminal && _connected) {
      if (_offlineProgressPublished) {
        _offlineProgressPublished = false;
        _updateUrlTestProgress(isRunning: false, isCancelled: false);
      }
      return;
    }
    _offlineProgressPublished = true;
    _urlTestProgressNotifier.value = session.progress;
    _urlTestInFlightNotifier.value = !session.isTerminal;
  }

  Future<void> _runActiveProxyUrlTest({bool haptic = true}) async {
    final selectionTag = _selectedProxyTag;
    final profile = _activeSubscription;
    final selection = _proxySelection.generation;
    final networkEpoch = _physicalNetworkEpoch;
    final runtimeGeneration = _runtimeOperations.currentKey.runtimeGeneration;
    final hasGroupMembers = _concreteTagsForProxyGroup(selectionTag).isNotEmpty;
    final pendingTarget = _currentResolvedActiveOutboundTag()?.trim() ?? '';
    final checkingTarget =
        pendingTarget.isNotEmpty &&
        (_latencyCoordinator.hasActiveTargetCheck(pendingTarget) ||
            (_latencyCoordinator.kind == LatencySessionKind.targeted &&
                _latencyCoordinator.isChecking(pendingTarget)));
    if (!hasGroupMembers &&
        (_userExcludedTags.contains(pendingTarget) || checkingTarget)) {
      // Ignore a repeated home tap before preparation can cancel the probe.
      return;
    }
    final reason = hasGroupMembers ? 'manual_active_group' : 'manual_active';
    if (!await _prepareManualUrlTest(reason) ||
        !mounted ||
        !_connected ||
        selectionTag != _selectedProxyTag ||
        !_proxySelection.isCurrentGeneration(selection) ||
        profile?.id != _activeSubscription?.id ||
        profile?.payloadRevision != _activeSubscription?.payloadRevision ||
        networkEpoch != _physicalNetworkEpoch ||
        runtimeGeneration != _runtimeOperations.currentKey.runtimeGeneration) {
      return;
    }

    final capabilities = _latencyCoordinator.capabilities;
    if (_concreteTagsForProxyGroup(selectionTag).isNotEmpty) {
      if (!capabilities.supportsGroupUrlTestSessions) {
        AppLogStore.warning('latency', 'active group URLTest not supported');
        return;
      }
      if (haptic) _haptic();
      _groupUrlTestScheduler.cancel();
      await _checkProxyGroup(
        selectionTag,
        force: true,
        reason: 'manual_active_group',
      );
      return;
    }
    final targetTag = _currentResolvedActiveOutboundTag()?.trim() ?? '';
    if (targetTag.isEmpty) {
      AppLogStore.warning(
        'latency',
        'targeted URLTest skipped: active outbound is unresolved',
      );
      return;
    }
    if ((pendingTarget.isNotEmpty && pendingTarget != targetTag) ||
        _userExcludedTags.contains(targetTag)) {
      return;
    }
    if (!capabilities.supportsTargetedUrlTest) {
      AppLogStore.warning('latency', 'active targeted URLTest not supported');
      return;
    }
    if (_recordUrlTestRejections(_runtimeRecovery.urlTestRejections, {
      targetTag,
    }, showReason: true).isNotEmpty) {
      return;
    }
    if (haptic) {
      _haptic();
    }
    _groupUrlTestScheduler.cancel();
    final test = _latencyCoordinator.runTarget(
      targetOutboundTag: targetTag,
      reason: 'manual_active',
      force:
          _latencyCoordinator.kind != LatencySessionKind.full ||
          _urlTestProgressResultForTag(targetTag) != null,
    );
    await test;
  }

  Set<String> _recordUrlTestRejections(
    Map<String, String> rejections,
    Set<String> requested, {
    bool showReason = false,
  }) {
    final reasons = <String, String>{
      for (final tag in requested) tag: ?rejections[tag],
    };
    if (reasons.isEmpty) return const {};
    _proxyRuntime.recordUrlTestRejections(reasons);
    _publishProxyRuntimeVisualStatesForUrlTestTags(reasons.keys);
    _updateUrlTestProgressForTags(reasons.keys);
    if (showReason && requested.length == 1) {
      _showAppSnackBar(reasons.values.single);
    }
    return reasons.keys.toSet();
  }

  Future<void> _runProxyUrlTest(String tag) async {
    if (_userExcludedTags.contains(tag)) return;
    final profile = _activeSubscription;
    final networkEpoch = _physicalNetworkEpoch;
    bool isCurrent() =>
        mounted &&
        _activeSubscription?.id == profile?.id &&
        _activeSubscription?.payloadRevision == profile?.payloadRevision &&
        _physicalNetworkEpoch == networkEpoch;
    if (!_connected) {
      if (!_foregroundLifecycleActive || _automaticSubscriptionApplyInFlight) {
        return;
      }
      final startupCore = _startupCoreReady;
      if (startupCore != null && !(await startupCore).isCompatible) return;
      if (!isCurrent() ||
          !await _ensureActiveSubscriptionHydratedForRuntime() ||
          !isCurrent()) {
        return;
      }
      _ensureActiveLookupCaches();
      final members = _concreteTagsForProxyGroup(tag).toSet();
      if (members.isEmpty &&
          (_activeOutboundByTagLookup.containsKey(tag) ||
              _proxyChainForTag(tag) != null)) {
        members.add(tag);
      }
      if (members.isEmpty) return;
      _haptic();
      _groupUrlTestScheduler.cancel();
      if (isLowestProxyTag(tag)) {
        // The global mode covers exactly the user-visible servers. Reuse
        // the sweep with bounded concurrency, progress and VPN handoff.
        await _startOfflineUrlTest();
      } else {
        await _startOfflineUrlTest(requestedTags: members, extendRows: true);
      }
      return;
    }
    final pendingTarget = latencyTargetTag(tag, _runtimeGroupSelections);
    if (_concreteTagsForProxyGroup(tag).isEmpty &&
        pendingTarget != null &&
        (_latencyCoordinator.hasActiveTargetCheck(pendingTarget) ||
            (_latencyCoordinator.kind == LatencySessionKind.targeted &&
                _latencyCoordinator.isChecking(pendingTarget)))) {
      return;
    }
    final preparation = _manualRowUrlTestPreparation ??=
        _prepareManualUrlTest('manual_row').whenComplete(() {
          _manualRowUrlTestPreparation = null;
        });
    if (!await preparation || !isCurrent()) return;
    _ensureActiveLookupCaches();
    if (!_activeOutboundByTagLookup.containsKey(tag) &&
        !_activeGroupByTagLookup.containsKey(tag) &&
        _proxyChainForTag(tag) == null &&
        !isLowestProxyTag(tag)) {
      AppLogStore.warning(
        'latency',
        'manual URLTest unknown outbound tag=$tag',
      );
      return;
    }
    if (_concreteTagsForProxyGroup(tag).isNotEmpty) {
      _haptic();
      _groupUrlTestScheduler.cancel();
      await _checkProxyGroup(tag, force: true, reason: 'manual_group');
      return;
    }
    final selectedTarget = latencyTargetTag(
      isLowestProxyTag(tag) ? (_runtimeLowestOutboundTagFor(tag) ?? tag) : tag,
      _runtimeGroupSelections,
    );
    final target = selectedTarget;
    if (target == null) {
      AppLogStore.warning(
        'latency',
        'manual URLTest group has no testable children tag=$tag',
      );
      return;
    }
    if (_recordUrlTestRejections(_runtimeRecovery.urlTestRejections, {
      target,
    }, showReason: true).isNotEmpty) {
      return;
    }
    _haptic();
    _groupUrlTestScheduler.cancel();
    final test = _latencyCoordinator.runTarget(
      targetOutboundTag: target,
      reason: 'manual_row',
      force:
          _latencyCoordinator.kind != LatencySessionKind.full ||
          _urlTestProgressResultForTag(target) != null,
    );
    final profileId = _activeSubscription?.id;
    final latencyRevision = _proxyRuntime.runtimeLatencyRevisions[target];
    await test;
    if (mounted &&
        profileId == _activeSubscription?.id &&
        latencyRevision != _proxyRuntime.runtimeLatencyRevisions[target]) {
      if (_latencyErrors[target] case final String error) {
        _showAppSnackBar(error);
      }
    }
    if (mounted &&
        _autoCheckServers &&
        _connected &&
        _foregroundLifecycleActive &&
        !_runtimeIntent.explicitStopInProgress &&
        !_runtimeTransitionInProgress &&
        !_latencyCoordinator.isRunning &&
        !_latencyCoordinator.hasManualTargetChecks &&
        !_groupUrlTestScheduler.hasPendingWork) {
      _schedulePeriodicGroupUrlTest();
    }
  }

  List<String> _concreteTagsForProxyGroup(
    String tag, {
    bool includeExcluded = false,
  }) {
    _ensureActiveLookupCaches();
    final lowest = isLowestProxyTag(tag);
    if (!lowest && !_activeGroupByTagLookup.containsKey(tag)) return const [];
    final visible = _proxyServerCatalog.tagsFor(_activeSubscription);
    if (!identical(_latencyMembersGroupSource, _activeGroupByTagLookup) ||
        !identical(_latencyMembersServerSource, visible)) {
      _latencyMembersGroupSource = _activeGroupByTagLookup;
      _latencyMembersServerSource = visible;
      _latencyMembersGraph = {
        for (final group in _activeGroupByTagLookup.values)
          group.tag: <String>{
            ...group.outboundTags,
            if (group.config['outbounds'] is List)
              ...(group.config['outbounds'] as List).whereType<String>(),
          },
      };
      _latencyMembersCache.clear();
    }
    final members = _latencyMembersCache.putIfAbsent(
      tag,
      () => lowest
          ? visible.toList(growable: false)
          : latencyConcreteGroupTags(tag, _latencyMembersGraph, visible),
    );
    if (includeExcluded) return members;
    final excluded = _userExcludedTags;
    return excluded.isEmpty
        ? members
        : members
              .where((tag) => !excluded.contains(tag))
              .toList(growable: false);
  }

  Future<bool> _checkProxyGroup(
    String tag, {
    required bool force,
    required String reason,
  }) async {
    final subscriptionId = _activeSubscription?.id;
    final revision = _activeSubscription?.payloadRevision;
    final epoch = _physicalNetworkEpoch;
    final selection = _proxySelection.generation;
    bool current() =>
        mounted &&
        _connected &&
        _foregroundLifecycleActive &&
        subscriptionId == _activeSubscription?.id &&
        revision == _activeSubscription?.payloadRevision &&
        epoch == _physicalNetworkEpoch &&
        _proxySelection.isCurrentGeneration(selection);
    final requested = <String>{
      ..._concreteTagsForProxyGroup(tag),
      if (reason == 'manual_active_group')
        ...[
          ?_currentResolvedActiveOutboundTag(),
        ].where((active) => !_userExcludedTags.contains(active)),
    };
    final rejected = reason == 'manual_group' || reason == 'manual_active_group'
        ? _recordUrlTestRejections(
            _runtimeRecovery.urlTestRejections,
            requested,
            showReason: true,
          )
        : const <String>{};
    final members = requested.difference(rejected);
    final success =
        reason == 'manual_group' &&
            !isLowestProxyTag(tag) &&
            current() &&
            _latencyCoordinator.capabilities.supportsTargetedUrlTest
        ? (await Future.wait([
            for (final member in members)
              _latencyCoordinator.runTarget(
                targetOutboundTag: member,
                reason: 'manual_row',
                force: force,
              ),
          ])).contains(true)
        : await _latencyCoordinator.runMembers(
            tags: members,
            reason: reason,
            force: force,
            hasFreshResult: _hasFreshUrlTestResult,
            isAvailable: (member) =>
                _urlTestProgressResultForTag(member) == true,
            isCurrent: current,
          );
    if (!success &&
        current() &&
        !_urlTestCancelled &&
        members.isNotEmpty &&
        members.every(
          (member) =>
              _hasFreshUrlTestResult(member) &&
              _urlTestProgressResultForTag(member) == false,
        )) {
      final context = _navigatorKey.currentContext;
      if (context != null && context.mounted) {
        _showAppSnackBar(
          AppLocalizations.of(context).proxyGroupNoAvailableServersMessage,
        );
      }
    }
    return success;
  }

  Future<void> _handleRuntimeLifecycleTimeout(
    RuntimeLifecycleResult result,
  ) async {
    if (!mounted) {
      return;
    }
    setState(() {
      _setConnectionPhase(AppConnectionPhase.failed);
    });
    _showAppSnackBar(_vpnStartTimedOutMessage);
  }

  Future<void> _startRuntimeWithBuild(
    SingboxConfigBuildResult build, {
    required bool useVpn,
    int? manualStartGeneration,
    int? automaticRecoveryGeneration,
    int? expectedExternalStopRevision,
  }) async {
    if ((manualStartGeneration != null &&
            !_manualRuntimeStartCurrent(manualStartGeneration)) ||
        (automaticRecoveryGeneration != null &&
            !_automaticRuntimeRecoveryCurrent(automaticRecoveryGeneration))) {
      _configCoordinator.discardPreparedConfigCandidate(build);
      return;
    }
    final result = await _configCoordinator.startRuntimeWithBuild(
      build,
      useVpn: useVpn,
      expectedExternalStopRevision: expectedExternalStopRevision,
    );
    if (!mounted) {
      return;
    }
    final manualStartCancelled =
        manualStartGeneration != null &&
        !_manualRuntimeStartCurrent(manualStartGeneration);
    final automaticRecoveryCancelled =
        automaticRecoveryGeneration != null &&
        !_automaticRuntimeRecoveryCurrent(automaticRecoveryGeneration);
    final disposition = _runtimeSession.classifyStartResult(
      result: result,
      manualStartCancelled: manualStartCancelled,
      automaticRecoveryCancelled: automaticRecoveryCancelled,
      runtimeDesiredByUser: _runtimeDesiredByUser,
    );
    if (disposition == RuntimeStartDisposition.cancelledNeedsCleanup) {
      try {
        await _singboxRuntime
            .stop(reason: 'cancelled_runtime_start_completed')
            .timeout(const Duration(seconds: 7));
      } catch (error, stackTrace) {
        AppLogStore.error(
          'sing-box',
          'late cancelled start cleanup failed: $error\n$stackTrace',
        );
      }
      return;
    }
    if (disposition == RuntimeStartDisposition.cancelled) {
      return;
    }
    if (disposition == RuntimeStartDisposition.success) {
      await _reassertPendingRuntimeProxySelectionAfterStart();
      return;
    }
    if (disposition == RuntimeStartDisposition.failed) {
      _clearRuntimeProxySelectionGuard();
      _runtimeIntent.clearRuntimeDesired();
      setState(() {
        _setConnectionPhase(AppConnectionPhase.failed);
      });
      _showAppSnackBar(
        result.timedOut ? _vpnStartTimedOutMessage : _vpnStartFailedMessage,
      );
    }
  }

  void _setConfigCoordinatorPhase(SingboxConfigCoordinatorPhase phase) {
    if (!mounted || _runtimeIntent.explicitStopInProgress) {
      return;
    }
    if (phase == SingboxConfigCoordinatorPhase.reconfiguring ||
        phase == SingboxConfigCoordinatorPhase.stopping) {
      _latencyCoordinator.cancel();
      _activeProxyIpController.cancelPending();
      _groupUrlTestScheduler.cancel();
    }
    setState(() {
      _setConnectionPhase(switch (phase) {
        SingboxConfigCoordinatorPhase.reconfiguring =>
          AppConnectionPhase.reconfiguring,
        SingboxConfigCoordinatorPhase.stopping => AppConnectionPhase.stopping,
        SingboxConfigCoordinatorPhase.connected => AppConnectionPhase.connected,
        SingboxConfigCoordinatorPhase.failed => AppConnectionPhase.failed,
      });
    });
  }

  void _showRuntimeConfigFailure({required bool timedOut}) {
    _showAppSnackBar(
      timedOut ? _vpnStartTimedOutMessage : _vpnStartFailedMessage,
    );
  }

  int _beginLocalProxySelection() {
    final hadPending = _proxySelection.hasPendingRuntimeSelection;
    final generation = _proxySelection.beginLocalSelection();
    if (hadPending) {
      _publishProxyRuntimeVisualStates();
    }
    return generation;
  }

  int _beginRuntimeProxySelectionGuard(String tag, String previousTag) {
    return _proxySelection.beginRuntimeSelection(
      tag: tag,
      previousTag: previousTag,
      onTimeout: _handleRuntimeProxySelectionTimeout,
      confirmationTimeout:
          _runtimeCommands.selectionTimeout + const Duration(seconds: 5),
    );
  }

  void _handleRuntimeProxySelectionTimeout(ProxySelectionTimeout timeout) {
    if (!mounted || !_proxySelection.isCurrentGeneration(timeout.generation)) {
      return;
    }
    AppLogStore.warning(
      'proxy',
      'runtime did not confirm selected outbound tag=${timeout.tag} '
          'previous=${timeout.previousTag ?? '<none>'}; restart suppressed',
    );
    // A start guard uses the same value for tag and previousTag. Its job is to
    // ignore a stale selector snapshot while the core starts; it is not a user
    // switch and therefore must not surface a misleading failure snackbar.
    if (!_proxySelection.pendingRuntimeSelectionIsStartGuard) {
      if (Platform.isAndroid) {
        unawaited(_reconcileRuntimeProxySelection(timeout.generation));
      } else {
        _clearRuntimeProxySelectionGuard(generation: timeout.generation);
      }
      _showAppSnackBar('Proxy switch was not confirmed. Try again.');
    } else {
      _clearRuntimeProxySelectionGuard(generation: timeout.generation);
    }
  }

  Future<void> _reconcileRuntimeProxySelection(int generation) async {
    if (!mounted ||
        !_proxySelection.isCurrentGeneration(generation) ||
        !_proxySelection.hasPendingRuntimeSelection) {
      return;
    }
    final subscriptionId = _activeSubscription?.id;
    final runtimeGeneration = _runtimeOperations.nativeRuntimeGeneration;
    final query = _singboxRuntime.querySelectedOutbounds();
    try {
      final snapshot = await query.timeout(const Duration(seconds: 5));
      await _completeRuntimeProxySelection(
        generation,
        runtimeGeneration,
        subscriptionId,
        snapshot,
      );
    } catch (error) {
      AppLogStore.warning('proxy', 'Cannot confirm runtime selector: $error');
      await _completeRuntimeProxySelection(
        generation,
        runtimeGeneration,
        subscriptionId,
        const {},
      );
      if (error is TimeoutException) {
        unawaited(
          query.then<void>(
            (snapshot) => _completeRuntimeProxySelection(
              generation,
              runtimeGeneration,
              subscriptionId,
              snapshot,
            ),
            onError: (Object _, StackTrace _) {},
          ),
        );
      }
    }
  }

  Future<void> _completeRuntimeProxySelection(
    int generation,
    int runtimeGeneration,
    String? subscriptionId,
    Map<String, dynamic> snapshot,
  ) async {
    final snapshotNetwork =
        (snapshot['networkGeneration'] as num?)?.toInt() ?? 0;
    if (mounted && snapshotNetwork > _networkInterfaceGeneration) {
      await _networkInterfaceUsable(reason: 'runtime_selector_confirmation');
    }
    if (!mounted) return;
    final activeSubscription = _activeSubscription;
    if (!_connected ||
        activeSubscription == null ||
        subscriptionId != activeSubscription.id ||
        runtimeGeneration != _runtimeOperations.nativeRuntimeGeneration ||
        !_proxySelection.isCurrentGeneration(generation) ||
        (!_proxySelection.hasPendingRuntimeSelection &&
            !_proxySelection.runtimeSelectionUnconfirmed)) {
      return;
    }
    final networkGeneration = _networkInterfaceGeneration;
    final actualFromQuery = ProxySelectionController.rootSelectionFromSnapshot(
      snapshot,
      runtimeGeneration: runtimeGeneration,
      networkGeneration: networkGeneration,
      minimumStateRevision: _lastNativeRuntimeStateRevision,
    );
    var actual = actualFromQuery ?? _currentNativeNetworkServerTag();
    if (actual != null &&
        actual != _proxySelection.pendingRuntimeSelectTag &&
        _proxySelection.validSelectedProxyTagForSubscription(
              activeSubscription,
              actual,
            ) !=
            actual) {
      actual = null;
    }
    _proxySelection.resolveRuntimeSelection(
      generation: generation,
      actualTag: actual,
    );
    if (actual != null) {
      final confirmedTag = actual;
      final updated = _withSelectedOutbound(activeSubscription, confirmedTag);
      final revision = snapshot['runtimeStateRevision'];
      if (actualFromQuery != null && revision is int) {
        _lastNativeRuntimeStateRevision = revision;
      }
      _runtimeOperations.synchronizeSelection(confirmedTag);
      setState(() {
        _subscriptions = _replaceSubscription(updated);
        _selectedProxyTag = confirmedTag;
        _displayProxyCache =
            _displayProxyForSelectedTag(confirmedTag) ?? _displayProxyCache;
      });
      _resetActiveProxyIpState(rebuild: false);
      final selections = snapshot['selectedOutbounds'];
      if (actualFromQuery != null && selections is Map && snapshotNetwork > 0) {
        _applyGroupUpdatesImpl(
          RuntimeGroupsEvent(
            runtimeGeneration: runtimeGeneration,
            networkGeneration: snapshotNetwork,
            groups: [
              for (final entry in selections.entries)
                if (entry.key is String && entry.value is String)
                  {'tag': entry.key, 'selected': entry.value},
            ],
          ),
        );
      } else if (actualFromQuery == null) {
        _restoreRuntimeDiagnosticsFromGroups(updated.id, confirmedTag);
      }
      unawaited(
        _proxySelection.enqueuePersistence(
          generation: generation,
          action: () => _persistSelectedProxySelection(
            updated,
            generation: generation,
            prepareConfigSnapshot: true,
          ),
        ),
      );
      _scheduleActiveOutboundIpRefresh();
    } else {
      setState(() {});
      unawaited(_syncRuntimeState());
      _showAppSnackBar(
        'Proxy switch was not confirmed. The displayed server is last known.',
      );
    }
    _publishProxyRuntimeVisualStates();
    _scheduleVpnNotificationSync();
    unawaited(_syncQuickSettingsTileLabel());
  }

  Future<void> _reassertPendingRuntimeProxySelectionAfterStart() async {
    final tag = _proxySelection.pendingRuntimeSelectTag?.trim() ?? '';
    if (tag.isEmpty) {
      return;
    }
    final generation = _proxySelection.generation;
    AppLogStore.info(
      'proxy',
      'reasserting selected outbound after runtime start tag=$tag',
    );
    final result = await _runtimeCommands.selectOutbound(
      tag,
      command: Platform.isAndroid
          ? (_, outboundTag) =>
                NetworkServerSettings.reassertAfterStart(outboundTag)
          : null,
    );
    if (!mounted ||
        !_proxySelection.isCurrentGeneration(generation) ||
        _proxySelection.pendingRuntimeSelectTag != tag ||
        result.status == RuntimeSelectionStatus.stale) {
      return;
    }
    if (!result.applied) {
      AppLogStore.warning(
        'proxy',
        'failed to reassert selected outbound after runtime start tag=$tag '
            'error=${result.error}',
      );
      return;
    }
    AppLogStore.info(
      'libbox call',
      'post-start selectOutbound done group=select outbound=$tag '
          'elapsedMs=${result.elapsed.inMilliseconds}',
    );
    _clearRuntimeProxySelectionGuard(generation: generation);
  }

  void _clearRuntimeProxySelectionGuard({int? generation}) {
    if (_proxySelection.clearRuntimeSelection(generation: generation)) {
      _publishProxyRuntimeVisualStates();
    }
  }

  Future<void> _persistSelectedProxyConfigSnapshot({
    required String reason,
    required int generation,
  }) async {
    if (!mounted || !_proxySelection.isCurrentGeneration(generation)) {
      return;
    }
    try {
      final build = await _configCoordinator
          .buildCurrentSingboxConfigInBackground(returnConfig: false);
      if (build == null ||
          !mounted ||
          !_proxySelection.isCurrentGeneration(generation)) {
        if (build != null) {
          _configCoordinator.discardPreparedConfigCandidate(build);
        }
        return;
      }
      await _configCoordinator.promotePreparedConfigBuild(build);
      _cacheLastStartedBuild(build);
      _configCoordinator.recordBuiltConfigLog(reason, build);
    } catch (error) {
      AppLogStore.warning(
        'proxy',
        'Failed to persist selected proxy config snapshot: $error',
      );
    }
  }

  void _cacheLastStartedBuild(SingboxConfigBuildResult build) {
    _runtimeRecovery.cacheStartedBuild(build);
    final migration = _pendingCoreConfigMigration;
    if (migration != null) {
      _settings.coreConfigSchemaVersion =
          migration.state.coreConfigSchemaVersion;
      _pendingCoreConfigMigration = null;
      _saveStateSoon();
      AppLogStore.info(
        'sing-box',
        'core config migration committed '
            'schema=${migration.state.coreConfigSchemaVersion}',
      );
    }
  }

  void _clearLastStartedBuildCache() {
    _runtimeRecovery.clearBuildCache();
  }

  SingboxConfigCoordinatorSnapshot _currentSingboxConfigSnapshot() {
    final routeData = _russiaRouteDataStatus;
    final adBlockStatus = ref.read(adBlockStatusProvider);
    return SingboxConfigCoordinatorSnapshot(
      connected: _connected,
      runtimeTransitionInProgress: _runtimeTransitionInProgress,
      externalStopRevision: _runtimeIntent.externalStopRevision,
      activeSubscription: _runtimeSubscription(),
      selectedProxyTag: _selectedProxyTag,
      excludedOutboundTags: _excludedRuntimeOutboundTags,
      vpnInboundEnabled: _vpnInboundEnabled,
      vpnMtu: _vpnMtu,
      vpnStrictRoute: _vpnStrictRoute,
      vpnEnableIpv6: _vpnEnableIpv6,
      vpnTunImplementation: _vpnTunImplementation,
      proxyInboundEnabled: _proxyInboundEnabled,
      proxyMixedListen: _proxyMixedListen,
      proxyMixedPort: _proxyMixedPort,
      proxyUsername: _proxyUsername,
      proxyPassword: _proxyPassword,
      dnsDirectResolver: _dnsDirectResolver,
      dnsProxyResolver: _dnsProxyResolver,
      dnsSecureOnly: _dnsSecureOnly,
      dnsDirectThroughProxy: _dnsDirectThroughProxy,
      urlTestUrl: _urlTestUrl,
      urlTestIntervalSeconds: _urlTestIntervalSeconds,
      urlTestTimeoutSeconds: _urlTestTimeoutSeconds,
      urlTestConcurrency: _urlTestConcurrency,
      urlTestUnavailableCheckIntervalSeconds:
          _urlTestUnavailableCheckIntervalSeconds,
      blockLeaks: _blockLeaks,
      adBlockEnabled: _adBlockEnabled,
      adBlockBlockRuleSetPath: adBlockStatus.blockRuleSetPath,
      adBlockAllowRuleSetPath: adBlockStatus.allowRuleSetPath,
      useRussiaRouteData: _useRussiaRouteData,
      routeDataAvailable: routeData.available,
      routeDataSourceKind: routeData.sourceKind,
      routeDataRelease: routeData.releaseTag ?? routeData.versionTag,
      russiaGeositeRuBlockedPath: routeData.geositeRuBlockedPath,
      russiaGeositeRuAvailableOnlyInsidePath:
          routeData.geositeRuAvailableOnlyInsidePath,
      russiaGeositeCategoryRuPath: routeData.geositeCategoryRuPath,
      russiaGeoipRuBlockedPath: routeData.geoipRuBlockedPath,
      russiaGeoipRuWhitelistPath: routeData.geoipRuWhitelistPath,
      russiaGeoipRuPath: routeData.geoipRuPath,
      russiaCuratedDirectServicesPath: routeData.curatedDirectServicesPath,
      russiaAiServicesPath: routeData.aiServicesPath,
      russiaSocialServicesPath: routeData.socialServicesPath,
      trafficRulePreset: _trafficRulePreset,
      trafficRuleOverrides: _settings.trafficRuleOverrides,
      bypassLocalNetwork: _bypassLocalNetwork,
      splitRoutingMode: _splitRoutingMode,
      splitRoutingPackages: _splitRoutingPackages,
      logLevel: _singBoxLogLevel,
      tcpFastOpenEnabled: _experimentalTcpFastOpen,
      tcpMultiPathEnabled: _experimentalTcpMultiPath,
      tlsFragmentationMode: _tlsFragmentationMode,
      allowUntrustedProxyCertificates: _allowUntrustedProxyCertificates,
      interruptExistingConnections: _experimentalInterruptExistingConnections,
      urlTestStrictTolerance: _experimentalUrlTestStrictTolerance,
      experimentalFakeIpEnabled: _experimentalFakeIpEnabled,
      markAllServersRussia: _activeSubscription?.markAllServersRussia ?? false,
      capabilities: _latencyCoordinator.capabilities,
      coreSettings: _settings.coreSettings,
    );
  }

  Future<LibboxCapabilities> _refreshCoreCapabilities() async {
    final startupCore = _startupCoreReady;
    if (startupCore != null) {
      final capabilities = await startupCore;
      if (!mounted) return LibboxCapabilities.incompatible;
      if (identical(_startupCoreReady, startupCore)) _startupCoreReady = null;
      if (capabilities.isCompatible) return capabilities;
    }
    final capabilities = await _singboxRuntime.getCoreCapabilities();
    _latencyCoordinator.updateCapabilities(capabilities);
    return capabilities;
  }

  void _startSingboxEvents() {
    _runtimeEvents.start();
    if (_foregroundLifecycleActive) {
      // A foreground VPN service can outlive the Flutter engine after the task
      // is swiped away. Explicitly reattach the new engine even though its
      // initial lifecycle state is already `resumed` and therefore produces no
      // didChangeAppLifecycleState callback.
      unawaited(_syncRuntimeUiForeground(true));
      _scheduleVpnNotificationSync();
    }
    unawaited(_syncRuntimeState());
  }

  void _updateNativeRuntimeState({
    required bool running,
    required int nativeRuntimeGeneration,
  }) {
    final previousGeneration = _runtimeOperations.nativeRuntimeGeneration;
    _runtimeOperations.updateRuntimeState(
      running: running,
      nativeRuntimeGeneration: nativeRuntimeGeneration,
    );
    if (running &&
        nativeRuntimeGeneration > 0 &&
        nativeRuntimeGeneration != previousGeneration &&
        _runtimeOperations.nativeRuntimeGeneration == nativeRuntimeGeneration) {
      _proxyRuntime.beginNewNativeRuntime();
    }
  }

  bool _acceptNativeRuntimeSnapshot(Map<String, dynamic> snapshot) {
    final stopRevision = (snapshot['externalStopRevision'] as num?)?.toInt();
    final stateRevision = (snapshot['runtimeStateRevision'] as num?)?.toInt();
    if (stopRevision != null &&
        stopRevision < _runtimeIntent.externalStopRevision) {
      return false;
    }
    if (stateRevision != null &&
        stateRevision < _lastNativeRuntimeStateRevision) {
      return false;
    }
    final newExternalStop =
        stopRevision != null &&
        _runtimeIntent.observeExternalStop(stopRevision);
    if (newExternalStop) {
      _cancelAutomaticRuntimeRecovery('external_stop');
      _cancelManualRuntimeStart('external_stop');
      _runtimeLifecycle.cancelStartWatchdog();
      _clearRuntimeProxySelectionGuard();
      _groupUrlTestScheduler.cancel();
      _networkRecovery.cancelDecision();
      if (mounted) {
        setState(() => _setConnectionPhase(AppConnectionPhase.idle));
        if (snapshot['running'] == false) {
          unawaited(_reloadDeferredSubscriptionAfterStop());
        }
      }
    } else if (stateRevision != null &&
        stateRevision <= _manualStartStateRevision &&
        _runtimeDesiredByUser &&
        _starting) {
      return false;
    }
    if (stateRevision != null) _lastNativeRuntimeStateRevision = stateRevision;
    return true;
  }

  void _handleRuntimeStateEvent(RuntimeStateEvent event) {
    if (!_acceptNativeRuntimeSnapshot(event.raw)) return;
    if (!event.running &&
        (event.hasError || _offlineProbeStartError != null) &&
        !_runtimeDesiredByUser &&
        _offlineUrlTestSession?.phase == OfflineUrlTestPhase.preparing &&
        _offlineProbeConfig != null) {
      _offlineProbeStartError ??= event.error;
      return;
    }
    final running = event.running;
    final mode = event.raw['mode']?.toString() ?? '';
    final nativeRuntimeGeneration =
        (event.raw['runtimeGeneration'] as num?)?.toInt() ?? 0;
    if (nativeRuntimeGeneration > 0 &&
        _runtimeOperations.nativeRuntimeGeneration > 0 &&
        nativeRuntimeGeneration < _runtimeOperations.nativeRuntimeGeneration) {
      AppLogStore.debug(
        'runtime',
        'ignored stale state event generation=$nativeRuntimeGeneration '
            'current=${_runtimeOperations.nativeRuntimeGeneration}',
      );
      return;
    }
    _updateNativeRuntimeState(
      running: running,
      nativeRuntimeGeneration: nativeRuntimeGeneration,
    );
    if (mode == 'probe' ||
        event.isStoppedProbeRuntime(_offlineProbeRuntimeGeneration)) {
      _offlineProbeRunning = running;
      if (running) _offlineProbeRuntimeGeneration = nativeRuntimeGeneration;
      if (!running &&
          _offlineUrlTestSession?.phase == OfflineUrlTestPhase.runningOffline) {
        _offlineUrlTestSession?.fail('probe_stopped');
        _publishOfflineUrlTestProgress();
      }
      return;
    }
    final error = event.error;
    final hasError = event.hasError;
    final wasRetryScheduled = _invalidOutboundRetryScheduled;
    final decision = _runtimeSession.decideStateEvent(
      running: running,
      hasError: hasError,
      transitionInProgress: _runtimeTransitionInProgress,
      retryScheduled: _invalidOutboundRetryScheduled,
      starting: _starting,
      stopping:
          _runtimeIntent.explicitStopInProgress ||
          _connectionPhase == AppConnectionPhase.stopping,
    );
    if (!mounted || decision.phase == AppConnectionPhase.stopping) return;
    var shouldSyncQuickSettingsTile = false;
    var shouldCancelLatency = false;
    setState(() {
      if (running) {
        if (event.raw['runtimeIntentFresh'] != false) {
          _runtimeIntent.restoreDesiredFromObservedRuntime();
        }
        _proxyLocationCoordinator.invalidateSignature();
      }
      _setConnectionPhase(
        decision.phase,
        retryScheduled: decision.retryScheduled,
      );
      if (decision.clearDisconnectedState) {
        shouldCancelLatency = true;
        shouldSyncQuickSettingsTile = true;
        _offlineUrlTestSession?.cancel();
        _offlineUrlTestSession = null;
        _offlineProbeConfig = null;
        _resetActiveProxyIpState();
        _proxyLocationCoordinator.reset();
        _resetTrafficDashboardData();
        _lowestLatency = null;
        _runtimeLowestOutboundTag = null;
        _runtimeLowestSelections.clear();
        _runtimeLatencies.clear();
        _unavailableLatencyTags.clear();
        _invalidatedLatencyTags.clear();
        _latencyErrors.clear();
        _latencyFailureCounts.clear();
        _groupUrlTestScheduler.cancel();
        _networkRecovery.cancelDecision();
        _applyRuntimeStateToDerivedCaches();
      }
    });
    if (shouldCancelLatency) {
      _latencyCoordinator.cancel();
    }
    _publishTrafficDashboardSnapshot();
    if (shouldSyncQuickSettingsTile) {
      unawaited(_syncQuickSettingsTileLabel());
    }
    _scheduleVpnNotificationSync();
    if (hasError) {
      unawaited(_handleRuntimeError(error ?? '', wasRetryScheduled));
    } else if (running) {
      _applyNativeNetworkServerSelection(event.raw);
      unawaited(_requestNotificationPermissionIfNeeded());
      unawaited(_refreshRuntimeDiagnosticsNetworkState());
      _scheduleActiveOutboundIpRefresh();
    }
  }

  void _applyNativeNetworkServerSelection(Map<String, dynamic> snapshot) {
    _nativeNetworkServerSnapshot = snapshot;
    _replayNativeNetworkServerSelection();
  }

  String? _currentNativeNetworkServerTag() {
    final profileId = _activeSubscription?.id;
    if (profileId == null) return null;
    return ProxySelectionController.networkServerSelectionFromSnapshot(
      _nativeNetworkServerSnapshot,
      runtimeGeneration: _runtimeOperations.nativeRuntimeGeneration,
      networkGeneration: _networkInterfaceGeneration,
      minimumStateRevision: _lastNativeRuntimeStateRevision,
      profileId: profileId,
    );
  }

  void _replayNativeNetworkServerSelection() {
    final subscription = _activeSubscription;
    if (!mounted ||
        !_connected ||
        _runtimeIntent.explicitStopInProgress ||
        subscription == null ||
        (_proxySelection.hasPendingRuntimeSelection &&
            !_proxySelection.pendingRuntimeSelectionIsStartGuard)) {
      return;
    }
    final tag = _currentNativeNetworkServerTag();
    if (tag == null ||
        (tag == _selectedProxyTag &&
            !_proxySelection.runtimeSelectionUnconfirmed) ||
        _userExcludedTags.contains(tag) ||
        _validSelectedProxyTagForSubscription(subscription, tag) != tag) {
      return;
    }
    final previousTag = _selectedProxyTag;
    final generation = _beginLocalProxySelection();
    _proxySelection.resolveRuntimeSelection(
      generation: generation,
      actualTag: tag,
    );
    final updated = _withSelectedOutbound(subscription, tag);
    _runtimeOperations.synchronizeSelection(tag);
    setState(() {
      _subscriptions = _replaceSubscription(updated);
      _activeLookupSubscription = null;
      _selectedProxyTag = tag;
      _displayProxyCache =
          _displayProxyForSelectedTag(tag) ?? _displayProxyCache;
    });
    _resetActiveProxyIpState(rebuild: false);
    _restoreRuntimeDiagnosticsFromGroups(subscription.id, tag);
    _publishProxyRuntimeVisualStatesForTags({previousTag, tag});
    _scheduleVpnNotificationSync();
    unawaited(_syncQuickSettingsTileLabel());
    unawaited(
      _proxySelection.enqueuePersistence(
        generation: generation,
        action: () => _persistSelectedProxySelection(
          updated,
          generation: generation,
          prepareConfigSnapshot: true,
        ),
      ),
    );
  }

  void _restoreRuntimeDiagnosticsFromGroups(String profileId, String tag) {
    final groupSelection = _lastRuntimeGroupSelection;
    if (!_runtimeOperations.diagnosticsReady &&
        groupSelection != null &&
        groupSelection.profileId == profileId &&
        groupSelection.runtime == _runtimeOperations.nativeRuntimeGeneration &&
        groupSelection.network == _networkInterfaceGeneration &&
        groupSelection.tag == tag) {
      _runtimeOperations.acceptGroupsSnapshot(
        nativeRuntimeGeneration: groupSelection.runtime,
        selectedTag: groupSelection.tag,
      );
      if (_runtimeOperations.diagnosticsReady) _onRuntimeDiagnosticsReady();
    }
  }

  void _handleRuntimeNetworkEvent(Map<String, dynamic> event) {
    final reason = event['reason']?.toString() ?? 'network';
    final interfaceName = event['interfaceName']?.toString();
    final interfaceIndex = (event['interfaceIndex'] as num?)?.toInt() ?? 0;
    final networkHandle = (event['networkHandle'] as num?)?.toInt() ?? 0;
    final networkGeneration =
        (event['networkGeneration'] as num?)?.toInt() ??
        ++_networkInterfaceGeneration;
    if (Platform.isAndroid &&
        (networkGeneration < _networkInterfaceGeneration ||
            networkGeneration <= _lastRuntimeNetworkEventGeneration)) {
      return;
    }
    _lastRuntimeNetworkEventGeneration = networkGeneration;
    AppLogStore.info(
      'network',
      'default network changed: $reason'
          '${interfaceName == null || interfaceName.isEmpty ? '' : ' ($interfaceName)'} '
          'networkGeneration=$networkGeneration selected=$_selectedProxyTag',
    );
    _networkInterfaceGeneration = networkGeneration;
    final usable =
        reason == 'default_interface' &&
        interfaceName != null &&
        interfaceName.isNotEmpty &&
        interfaceIndex > 0;
    final physicalKey = usable
        ? physicalNetworkKey(
            networkHandle: networkHandle,
            interfaceName: interfaceName,
            interfaceIndex: interfaceIndex,
          )
        : '';
    final physicalChanged = physicalNetworkChanged(
      _physicalInterfaceKey,
      physicalKey,
    );
    if (physicalChanged) {
      ++_physicalNetworkEpoch;
      if (Platform.isAndroid) {
        // Group history has no request identity and only whole-second timestamps.
        _networkLatencyHistoryNotBeforeSeconds =
            DateTime.now().millisecondsSinceEpoch ~/ 1000 + 1;
      }
      _publicIpController.invalidate();
      final logicalSession = _offlineUrlTestSession;
      if (logicalSession != null && !logicalSession.isTerminal) {
        logicalSession.reconcile(
          fingerprint: logicalSession.fingerprint,
          physicalNetworkEpoch: _physicalNetworkEpoch,
        );
        _publishOfflineUrlTestProgress();
      } else if (logicalSession != null) {
        _offlineUrlTestSession = null;
        _offlineProbeConfig = null;
        _urlTestProgressNotifier.value = const UrlTestProgressState();
      }
      final invalidated = _proxyRuntime.invalidateNetworkMeasurements(<String>{
        ..._activeOutboundByTagLookup.keys,
        ..._runtimeLatencies.keys,
      });
      if (invalidated) _publishProxyRuntimeVisualStates();
    }
    _physicalInterfaceKey = physicalKey;
    final diagnosticsWereReady = _runtimeOperations.diagnosticsReady;
    _runtimeOperations.updateNetwork(
      generation: networkGeneration,
      usable: usable,
    );
    _serverConnectionInfo.value = _currentServerConnectionInfo();
    if (mounted) {
      ref
          .read(vpnRuntimeStateProvider.notifier)
          .updateNetwork(generation: networkGeneration, usable: usable);
    }
    _runtimeCommands.invalidate();
    if (physicalChanged || !usable) _latencyCoordinator.cancel();
    if (physicalChanged &&
        usable &&
        _offlineUrlTestSession != null &&
        !_offlineUrlTestSession!.isTerminal) {
      unawaited(
        _restartLogicalUrlTestAfterNetworkChange(_offlineUrlTestSession!),
      );
    }
    _activeProxyIpController.cancelPending();
    _groupUrlTestScheduler.cancel();
    if (!usable) {
      AppLogStore.warning(
        'network',
        'default interface unavailable reason=$reason '
            'networkGeneration=$networkGeneration selected=$_selectedProxyTag',
      );
    }
    if (!_connected || _runtimeTransitionInProgress) {
      return;
    }

    // A new native runtime may report the same underlying Android Network.
    // Keep the offline sweep's latencies; only a physical handover makes them
    // stale. The changed-network branch above already invalidated those tags.
    if (physicalChanged) {
      _resetActiveProxyIpState(rebuild: false);
      _proxyLocationCoordinator.reset();
      _proxyLocationCoordinator.invalidateSignature();
      _urlTestCancelled = false;
      _updateUrlTestProgress(isRunning: false, isCancelled: false);
    }
    if (!diagnosticsWereReady && _runtimeOperations.diagnosticsReady) {
      _onRuntimeDiagnosticsReady();
    }
    _replayPendingRuntimeGroups();
    _scheduleVpnNotificationSync();
    if (!_foregroundLifecycleActive) {
      _deferredAutomaticUrlTest.defer();
      _runtimeIntent.deferRetryUntilResume();
      return;
    }
    if (usable && physicalChanged) {
      // Give the new transport a moment to settle. With automatic full-list
      // checks disabled, only the selected outbound will be probed; otherwise
      // the scheduled exhaustive sweep follows the user's setting.
      _scheduleActiveOutboundIpRefresh(
        delay: const Duration(seconds: 2),
        forceRefresh: true,
      );
      _scheduleNetworkRecovery(
        reason: 'default_interface_changed',
        networkGeneration: networkGeneration,
      );
      // Replaying groups above can make a new runtime ready on this event.
      // Its first probe already covers the now-current physical transport.
      if (_groupUrlTestScheduler.pendingReason != 'runtime_diagnostics_ready') {
        _scheduleGroupUrlTest(
          reason: 'network_changed',
          delay: const Duration(milliseconds: 2500),
        );
      }
      return;
    }
    _networkRecovery.cancelDecision();
  }

  Future<void> _restartLogicalUrlTestAfterNetworkChange(
    OfflineUrlTestSession session,
  ) async {
    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (!mounted ||
        _offlineUrlTestSession != session ||
        session.isTerminal ||
        session.phase == OfflineUrlTestPhase.pausingForVpn) {
      return;
    }
    for (var attempt = 0; attempt < 60; attempt++) {
      if (!mounted || _offlineUrlTestSession != session || session.isTerminal) {
        return;
      }
      if ((_offlineProbeRunning || _connected) &&
          !_latencyCoordinator.isRunning &&
          await _runtimeOperations.refreshUrlTestReadiness(
            () => _networkInterfaceUsable(reason: 'offline_network_restart'),
          )) {
        if (_offlineProbeRunning) {
          session.runOffline();
        } else {
          session.resumeOnVpn();
        }
        _publishOfflineUrlTestProgress();
        await _runLogicalUrlTest(session, session.pendingTags);
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    session.fail('network_not_ready');
    _publishOfflineUrlTestProgress();
  }

  void _handleRuntimeUrlTestEvent(RuntimeUrlTestEvent event) {
    if (!mounted ||
        (!_connected && !_offlineProbeRunning) ||
        (_runtimeTransitionInProgress &&
            _offlineUrlTestSession?.phase != OfflineUrlTestPhase.runningVpn)) {
      return;
    }
    final currentRuntimeGeneration = _runtimeOperations.nativeRuntimeGeneration;
    if (event.runtimeGeneration <= 0 ||
        event.runtimeGeneration != currentRuntimeGeneration) {
      return;
    }
    final result = event.result;
    final logicalSession = _offlineUrlTestSession;
    if (logicalSession != null &&
        !logicalSession.isTerminal &&
        result != null &&
        (result.logicalSessionId != logicalSession.id ||
            result.physicalNetworkEpoch !=
                logicalSession.physicalNetworkEpoch)) {
      return;
    }
    if (result != null &&
        result.networkGeneration == _networkInterfaceGeneration) {
      if (_latencyCoordinator.awaitingCoreSession &&
          !_latencyCoordinator.hasActiveTargetCheck(result.tag)) {
        _pendingUrlTestResults.remember(result);
      } else {
        _applyRuntimeUrlTestResult(result);
      }
    }
    final session = event.session;
    if (logicalSession != null &&
        !logicalSession.isTerminal &&
        session != null &&
        (session.logicalSessionId != logicalSession.id ||
            session.physicalNetworkEpoch !=
                logicalSession.physicalNetworkEpoch)) {
      return;
    }
    if (session != null &&
        session.networkGeneration == _networkInterfaceGeneration) {
      final accepted = _latencyCoordinator.handleCoreSession(
        sessionId: session.sessionId,
        groupTag: session.groupTag,
        targetTag: session.targetTag,
        mode: session.mode,
        state: session.state,
        terminalReason: session.terminalReason,
        available: session.available,
      );
      if (accepted && session.targetTag.trim().isEmpty) {
        if (!_partialGroupUrlTestInProgress) {
          _urlTestProgressCounter.applyCoreSessionSnapshot(
            total: session.total,
            completed: session.completed,
          );
        }
        _urlTestProgressNotifier.value = _urlTestProgressCounter.state(
          isRunning: session.state == 'running',
          isCancelled: session.state == 'cancelled',
          showCheckProgress: _latencyCoordinator.isCurrentSessionUserSweep,
        );
        if (logicalSession != null) _publishOfflineUrlTestProgress();
      }
      if (accepted && session.state == 'running') {
        for (final pending in _pendingUrlTestResults.takeForSession(
          session.sessionId,
        )) {
          _applyRuntimeUrlTestResult(pending);
        }
      }
    }
  }

  void _applyRuntimeUrlTestResult(
    RuntimeUrlTestResult result, {
    bool borrowedStartupResult = false,
  }) {
    final available =
        result.delay > 0 &&
        result.status.toLowerCase() !=
            ProxyRuntimeController.urlTestStatusUnavailable;
    final accepted = _latencyCoordinator.handleCoreResult(
      tag: result.tag,
      sessionId: result.sessionId,
      revision: result.revision,
      borrowedStartupResult: borrowedStartupResult,
      available: available,
    );
    if (!accepted) return;
    final logicalSession = _offlineUrlTestSession;
    if (logicalSession != null &&
        !logicalSession.isTerminal &&
        !logicalSession.accept(
          tag: result.tag,
          delayMillis: result.delay,
          available: available,
          logicalSessionId: result.logicalSessionId,
          physicalNetworkEpoch: result.physicalNetworkEpoch,
        )) {
      return;
    }
    if (logicalSession != null) _publishOfflineUrlTestProgress();
    final affectedTags = _proxyRuntime.applyUrlTestResult(
      tag: result.tag,
      measuredAtMillis: result.measuredAtMillis,
      delay: result.delay,
      status: result.status,
      error: result.error,
      revision: result.revision,
    );
    if (affectedTags.isEmpty) return;
    _publishProxyRuntimeVisualStatesForUrlTestTags(affectedTags);
    if (logicalSession == null || (logicalSession.isTerminal && _connected)) {
      _updateUrlTestProgressForTags(affectedTags);
    }
    unawaited(_syncQuickSettingsTileLabel());
    if (available) {
      _ensureActiveLookupCaches();
      final outbound = _activeOutboundByTagLookup[result.tag];
      final profileId = _activeSubscription?.id;
      if (outbound != null &&
          profileId != null &&
          (outbound.info.latestPing != result.delay ||
              _dirtyLatestPings.containsKey('$profileId\n${result.tag}'))) {
        _dirtyLatestPings['$profileId\n${result.tag}'] = (
          profileId: profileId,
          profileToken: SubscriptionStore.latestPingWriteToken(profileId),
          tag: result.tag,
          outboundKey: SubscriptionStore.outboundIdentityKey(outbound.config),
          ping: result.delay,
          retries: 0,
        );
        _schedulePersistLatestPings();
      }
    }
  }

  Timer? _persistLatestPingsDebounceTimer;
  final Map<String, _PendingLatestPing> _dirtyLatestPings = {};

  void _schedulePersistLatestPings() {
    _persistLatestPingsDebounceTimer?.cancel();
    _persistLatestPingsDebounceTimer = Timer(const Duration(seconds: 3), () {
      _persistLatestPingsDebounceTimer = null;
      _flushPendingLatestPings();
    });
  }

  void _flushPendingLatestPings({bool updateCatalog = true}) {
    _persistLatestPingsDebounceTimer?.cancel();
    _persistLatestPingsDebounceTimer = null;
    if (_dirtyLatestPings.isEmpty) return;
    final pending = Map.of(_dirtyLatestPings);
    _dirtyLatestPings.clear();
    final byProfile = <String, List<_PendingLatestPing>>{};
    for (final entry in pending.values) {
      if (!SubscriptionStore.isCurrentLatestPingWriteToken(
        entry.profileId,
        entry.profileToken,
      )) {
        continue;
      }
      byProfile.putIfAbsent(entry.profileId, () => []).add(entry);
    }
    for (final batch in byProfile.entries) {
      _proxyChainTargetSourceCache.remove(batch.key);
      if (updateCatalog) {
        ref
            .read(subscriptionCatalogProvider.notifier)
            .updateLatestPings(
              batch.key,
              {for (final entry in batch.value) entry.tag: entry.ping},
              expectedOutboundKeys: {
                for (final entry in batch.value) entry.tag: entry.outboundKey,
              },
            );
      }
      unawaited(_persistLatestPingBatch(batch.key, batch.value));
    }
  }

  Future<void> _persistLatestPingBatch(
    String profileId,
    List<_PendingLatestPing> entries,
  ) async {
    try {
      await SubscriptionStore.saveLatestPingsInBackground(
        profileId,
        {for (final entry in entries) entry.tag: entry.ping},
        expectedProfileToken: entries.first.profileToken,
        expectedOutboundKeys: {
          for (final entry in entries) entry.tag: entry.outboundKey,
        },
      );
      _proxyChainTargetSourceCache.remove(profileId);
    } catch (error, stackTrace) {
      AppLogStore.warning(
        'latency',
        'failed to persist URLTest latency for profile=$profileId: $error\n$stackTrace',
      );
      var shouldRetry = false;
      for (final entry in entries) {
        final key = '$profileId\n${entry.tag}';
        if (_dirtyLatestPings.containsKey(key)) continue;
        final retries = entry.retries + 1;
        _dirtyLatestPings[key] = (
          profileId: profileId,
          profileToken: entry.profileToken,
          tag: entry.tag,
          outboundKey: entry.outboundKey,
          ping: entry.ping,
          retries: retries,
        );
        shouldRetry = shouldRetry || retries <= 3;
      }
      if (shouldRetry && mounted) {
        // Three automatic retries, then retain the dirty values for the next
        // result or lifecycle flush instead of spinning on a broken store.
        _schedulePersistLatestPings();
      }
    }
  }

  Future<bool> _syncRuntimeState() async {
    final manualGeneration = _runtimeIntent.manualStartGeneration;
    try {
      final status = await _singboxRuntime.status();
      if (!mounted || !_foregroundLifecycleActive) return false;
      if (manualGeneration != _runtimeIntent.manualStartGeneration) {
        return false;
      }
      if (!_acceptNativeRuntimeSnapshot(status)) return false;
      if (status['running'] is! bool) return false;
      final running = status['running'] == true;
      _updateNativeRuntimeState(
        running: running,
        nativeRuntimeGeneration:
            (status['runtimeGeneration'] as num?)?.toInt() ?? 0,
      );
      if (running && status['mode'] == 'probe') {
        _offlineProbeRunning = true;
        _offlineProbeRuntimeGeneration =
            (status['runtimeGeneration'] as num?)?.toInt() ?? 0;
        if (_offlineUrlTestSession == null) {
          // A probe outlived its Flutter owner; it must not masquerade as VPN.
          unawaited(
            _stopOfflineProbe().catchError((Object error) {
              AppLogStore.warning(
                'latency',
                'orphan probe stop failed: $error',
              );
            }),
          );
        }
        return true;
      }
      if (!running &&
          !_connected &&
          _offlineUrlTestSession != null &&
          _offlineProbeRuntimeGeneration > 0 &&
          (status['runtimeGeneration'] as num?)?.toInt() ==
              _offlineProbeRuntimeGeneration) {
        return true;
      }
      final recordedServiceAlive = status['recordedServiceAlive'] == true;
      final runtimeIntentFresh = status['runtimeIntentFresh'] == true;
      final activeRuntimeOwner = status['activeRuntimeOwner'] == true;
      final nativeRecoveryPending = nativeRuntimeRecoveryPending(
        running: running,
        recordedServiceAlive: recordedServiceAlive,
        activeRuntimeOwner: activeRuntimeOwner,
        runtimeIntentFresh: runtimeIntentFresh,
      );
      final localTransitionPending =
          _starting ||
          _invalidOutboundRetryScheduled ||
          _runtimeLifecycle.startWatchdogActive;
      final decision = _runtimeSession.decideStatus(
        running: running,
        nativeRecoveryPending: nativeRecoveryPending,
        localTransitionPending: localTransitionPending,
        retryScheduled: _invalidOutboundRetryScheduled,
        stopping:
            _runtimeIntent.explicitStopInProgress ||
            _connectionPhase == AppConnectionPhase.stopping,
      );
      if (decision.phase == AppConnectionPhase.stopping) return true;
      if (nativeRecoveryPending) {
        _logRuntimeRecoveryStatus(status);
      }
      final now = DateTime.now();
      final syncedTraffic = _appTrafficMonitor.reduceRuntimeStatus(status);
      setState(() {
        if (running) {
          if (status['runtimeIntentFresh'] != false) {
            _runtimeIntent.restoreDesiredFromObservedRuntime();
          }
        }
        _setConnectionPhase(
          decision.phase,
          retryScheduled: decision.retryScheduled,
        );
        _appTrafficMonitor.applyStatus(syncedTraffic);
        if (running) {
          _appTrafficMonitor.recordTrafficSample(now);
        } else if (!nativeRecoveryPending) {
          _resetTrafficDashboardData();
          _groupUrlTestScheduler.cancel();
        }
      });
      _publishTrafficDashboardSnapshot();
      if (running) _applyNativeNetworkServerSelection(status);
      if (running &&
          await _networkInterfaceUsable(reason: 'runtime_sync_running')) {
        _scheduleActiveOutboundIpRefresh();
      } else if (running) {
        AppLogStore.warning(
          'runtime',
          'runtime sync running but interface is not usable yet',
        );
      }
      return true;
    } catch (_) {
      // Ignore transient sync failures: live EventChannel events still drive state.
      return false;
    }
  }

  void _logRuntimeRecoveryStatus(Map<String, dynamic> status) {
    final now = DateTime.now();
    if (!_runtimeSession.shouldLogRecoveryStatus(
      now: now,
      interval: _runtimeRecoveryStatusLogInterval,
    )) {
      return;
    }
    AppLogStore.warning(
      'runtime',
      'runtime sync pending native recovery '
          'running=${status['running']} '
          'recordedAlive=${status['recordedServiceAlive']} '
          'recordedMode=${status['recordedServiceMode'] ?? ''} '
          'intentFresh=${status['runtimeIntentFresh']} '
          'intentMode=${status['runtimeIntentMode'] ?? ''} '
          'intentReason=${status['runtimeIntentReason'] ?? ''} '
          'intent=${status['runtimeIntentState'] ?? ''} '
          'service=${status['recordedServiceState'] ?? ''}',
    );
  }

  Future<void> _handleRuntimeError(String error, bool wasRetryScheduled) async {
    AppLogStore.error('sing-box', error);
    if (!_runtimeDesiredByUser) {
      AppLogStore.info(
        'runtime',
        'ignored runtime error after explicit stop: $error',
      );
      if (mounted && _connectionPhase != AppConnectionPhase.stopping) {
        setState(() {
          _setConnectionPhase(AppConnectionPhase.idle);
        });
      }
      return;
    }
    if (wasRetryScheduled &&
        _runtimeRecovery.isTransientConfigRetryError(error)) {
      AppLogStore.warning(
        'sing-box',
        'Retrying after transient config decode failure: $error',
      );
      _runtimeRecovery.cancelRetry();
      _scheduleInvalidOutboundRetry(
        'retry after transient config decode failure',
      );
      return;
    }
    if (wasRetryScheduled) {
      _runtimeRecovery.cancelRetry();
    }
    bool recovered;
    try {
      recovered = await _tryRecoverFromInvalidOutbound(error);
    } catch (recoveryError, recoveryStackTrace) {
      // Recovery rebuilds can throw (incompatible libbox contract, missing
      // config path). This handler is often invoked unawaited, so an escaping
      // error would leave the user stuck on "Recovering" with the desired
      // runtime intent still set and no failure dialog.
      AppLogStore.error(
        'sing-box',
        'Automatic outbound recovery failed: $recoveryError\n'
            '$recoveryStackTrace',
      );
      recovered = false;
    }
    if (recovered) {
      if (mounted) {
        setState(() {
          _setConnectionPhase(
            AppConnectionPhase.recovering,
            retryScheduled: true,
          );
        });
      }
      return;
    }
    if (mounted) {
      setState(() {
        _runtimeIntent.clearRuntimeDesired();
        _setConnectionPhase(AppConnectionPhase.failed);
      });
    } else {
      _runtimeIntent.clearRuntimeDesired();
      _setConnectionPhase(AppConnectionPhase.failed);
    }
    if (_runtimeRecovery.shouldPresentRuntimeError(error)) {
      unawaited(_showCoreStartFailedDialog(error));
    }
  }

  Future<bool> _tryRecoverFromInvalidOutbound(String error) async {
    final recovery = await _runtimeRecovery.registerInvalidOutboundError(
      error,
      loadFallbackTagsByIndex: () async {
        // Cache miss: fall back to a one-off build to map index→tag.
        final build = await _configCoordinator
            .buildCurrentSingboxConfigInBackground(
              dropStale: false,
              prepareConfig: false,
              validateConfig: false,
            );
        return build?.plan.proxyOutboundTagsByIndex;
      },
    );
    if (recovery == null) {
      return false;
    }
    AppLogStore.warning(
      'sing-box',
      'Skipping invalid outbound "${recovery.tag}": ${recovery.reason}',
    );
    _warnIfNoOutboundsRemainAfterDropInvalid();
    _scheduleInvalidOutboundRetry(
      'retry without invalid outbound ${recovery.tag}',
    );
    return true;
  }

  void _warnIfNoOutboundsRemainAfterDropInvalid() {
    final subscription = _activeSubscription;
    if (subscription == null) {
      return;
    }
    final hasRemainingOutbounds = _runtimeRecovery.hasRemainingOutbounds(
      subscription.outbounds
          .where((outbound) => !outbound.info.deleted)
          .map((outbound) => outbound.tag),
    );
    if (hasRemainingOutbounds) {
      if (_lastEmptyAfterDropInvalidWarningSubscriptionId == subscription.id) {
        _lastEmptyAfterDropInvalidWarningSubscriptionId = null;
      }
      return;
    }
    if (_lastEmptyAfterDropInvalidWarningSubscriptionId == subscription.id) {
      return;
    }
    _lastEmptyAfterDropInvalidWarningSubscriptionId = subscription.id;
    final context = _navigatorKey.currentContext;
    final message = context == null
        ? 'No valid outbounds remain after drop invalid.'
        : AppLocalizations.of(context).noValidOutboundsAfterDropInvalidWarning;
    AppLogStore.warning('subscription', message);
    if (context != null) {
      unawaited(
        _showNoValidOutboundsDialog(
          title: AppLocalizations.of(context).noValidOutboundsTitle,
          message: AppLocalizations.of(
            context,
          ).noValidOutboundsAfterDropInvalidMessage,
        ),
      );
    }
  }

  bool _applyStartupValidationResult(
    SingboxConfigBuildResult build,
    String reason,
  ) {
    if (build.selectorDefaultTag == xrayProfileRejectTag) {
      AppLogStore.warning('sing-box', 'No usable provider route ($reason)');
      return false;
    }
    final validation = _runtimeRecovery.validateStartupBuild(build, reason);
    final warning = validation.warning;
    if (warning != null) {
      AppLogStore.warning('sing-box', warning);
      if (validation.selectedProxyInvalid && build.selectorDefaultTag != null) {
        _selectedProxyTag = build.selectorDefaultTag!;
      }
    }
    return validation.canStart;
  }

  void _scheduleInvalidOutboundRetry(String reason) {
    if (!mounted || _invalidOutboundRetryScheduled || !_runtimeDesiredByUser) {
      return;
    }
    if (!_foregroundLifecycleActive) {
      _runtimeIntent.deferRetryUntilResume();
      return;
    }
    _runtimeIntent.clearRetryOnResume();
    if (mounted) {
      setState(() {
        _setConnectionPhase(
          AppConnectionPhase.recovering,
          retryScheduled: true,
        );
      });
    } else {
      _setConnectionPhase(AppConnectionPhase.recovering, retryScheduled: true);
    }
    _runtimeRecovery.scheduleRetry((retryGeneration) {
      unawaited(_runInvalidOutboundRetry(reason, retryGeneration));
    });
  }

  Future<void> _runInvalidOutboundRetry(
    String reason,
    int retryGeneration,
  ) async {
    if (!_automaticRuntimeRecoveryCurrent(retryGeneration)) {
      return;
    }
    final expectedExternalStopRevision = _runtimeIntent.externalStopRevision;
    AppLogStore.info('sing-box', reason);
    try {
      try {
        await _singboxRuntime.stop(reason: 'invalid_outbound_retry');
      } catch (_) {}
      if (!_automaticRuntimeRecoveryCurrent(retryGeneration)) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if (!_automaticRuntimeRecoveryCurrent(retryGeneration)) {
        return;
      }
      if (await _tryFastRetryViaMutation(
        reason,
        retryGeneration,
        expectedExternalStopRevision,
      )) {
        return;
      }
      if (!_automaticRuntimeRecoveryCurrent(retryGeneration)) {
        return;
      }
      final build = await _configCoordinator
          .buildCurrentSingboxConfigInBackground(
            dropStale: false,
            returnConfig: true,
          );
      if (build == null) {
        if (mounted) {
          setState(() {
            _setConnectionPhase(AppConnectionPhase.failed);
          });
        } else {
          _setConnectionPhase(AppConnectionPhase.failed);
        }
        return;
      }
      if (!_automaticRuntimeRecoveryCurrent(retryGeneration)) {
        _configCoordinator.discardPreparedConfigCandidate(build);
        return;
      }
      if (!_applyStartupValidationResult(build, reason)) {
        _configCoordinator.discardPreparedConfigCandidate(build);
        if (mounted) {
          setState(() {
            _setConnectionPhase(AppConnectionPhase.failed);
          });
        } else {
          _setConnectionPhase(AppConnectionPhase.failed);
        }
        _showNoValidOutboundsWarning();
        return;
      }
      await _startRuntimeWithBuild(
        build,
        useVpn: _vpnInboundEnabled,
        automaticRecoveryGeneration: retryGeneration,
        expectedExternalStopRevision: expectedExternalStopRevision,
      );
    } catch (error, stackTrace) {
      if (!_automaticRuntimeRecoveryCurrent(retryGeneration)) {
        return;
      }
      AppLogStore.error(
        'sing-box',
        'automatic outbound recovery failed: $error\n$stackTrace',
      );
      await _handleRuntimeError(error.toString(), true);
    }
  }

  bool _automaticRuntimeRecoveryCurrent(int generation) {
    return _runtimeRecovery.isCurrent(
      generation,
      ownerActive: mounted && _runtimeDesiredByUser,
    );
  }

  void _cancelAutomaticRuntimeRecovery(String reason) {
    final hadPendingRecovery =
        _invalidOutboundRetryScheduled || _retryRuntimeOnResume;
    _runtimeIntent.clearRetryOnResume();
    _runtimeRecovery.cancelRetry();
    if (hadPendingRecovery) {
      AppLogStore.info('runtime', 'automatic recovery cancelled: $reason');
    }
  }

  Future<bool> _tryFastRetryViaMutation(
    String reason,
    int retryGeneration,
    int expectedExternalStopRevision,
  ) async {
    if (!_automaticRuntimeRecoveryCurrent(retryGeneration)) {
      return true;
    }
    final configPath = await _configCoordinator.ensureSingboxConfigPath();
    if (!_automaticRuntimeRecoveryCurrent(retryGeneration)) {
      return true;
    }
    if (configPath == null || configPath.trim().isEmpty) {
      return false;
    }
    final mutationInput = _runtimeRecovery.createMutationInput(configPath);
    if (mutationInput == null) {
      return false;
    }
    final ConfigMutationResult mutation;
    try {
      mutation = await mutateSingboxConfigInBackground(mutationInput);
    } catch (error) {
      AppLogStore.warning(
        'sing-box',
        'Fast retry mutation failed for "${mutationInput.tagToRemove}", '
            'falling back to rebuild: $error',
      );
      return false;
    }
    if (!_automaticRuntimeRecoveryCurrent(retryGeneration)) {
      return true;
    }
    _runtimeRecovery.applyMutation(mutation);
    if (mutation.startableProxyCount == 0) {
      if (mounted) {
        setState(() {
          _setConnectionPhase(AppConnectionPhase.failed);
        });
      } else {
        _setConnectionPhase(AppConnectionPhase.failed);
      }
      _showNoValidOutboundsWarning();
      return true;
    }
    final route = mutation.config['route'] as Map<String, dynamic>?;
    final routeRules = (route?['rules'] as List?) ?? const [];
    final inbounds = (mutation.config['inbounds'] as List?) ?? const [];
    final build = SingboxConfigBuildResult(
      plan: SingboxBuildPlan(
        config: mutation.config,
        proxyOutboundTagsByIndex: mutation.proxyOutboundTagsByIndex,
        visibleProxyOutboundCount: mutation.startableProxyCount,
        urlTestOutboundTags: _runtimeRecovery.lastStartedUrlTestOutboundTags
            .toList(growable: false),
      ),
      configJson: '',
      configPath: mutation.configPath,
      configLength: 0,
      configOutboundCount: mutation.outboundCount,
      configInboundCount: inbounds.length,
      configRouteRuleCount: routeRules.length,
      invalidOutbounds: const <InvalidStartupOutbound>[],
      invalidOutboundCount: 0,
      selectedProxyInvalid: false,
      startableOutboundCount: mutation.startableProxyCount,
    );
    AppLogStore.info(
      'sing-box',
      'Fast retry: applied in-memory mutation excluding '
          '"${mutationInput.tagToRemove}" '
          '(${mutation.outboundCount} outbounds remain)',
    );
    if (!_automaticRuntimeRecoveryCurrent(retryGeneration)) {
      return true;
    }
    await _startRuntimeWithBuild(
      build,
      useVpn: _vpnInboundEnabled,
      automaticRecoveryGeneration: retryGeneration,
      expectedExternalStopRevision: expectedExternalStopRevision,
    );
    return true;
  }

  void _showNoValidOutboundsWarning() {
    final context = _navigatorKey.currentContext;
    final message = context == null
        ? 'No valid outbounds remain in the selected subscription.'
        : AppLocalizations.of(context).noValidOutboundsWarning;
    AppLogStore.warning('subscription', message);
    if (context != null) {
      unawaited(
        _showNoValidOutboundsDialog(
          title: AppLocalizations.of(context).noValidOutboundsTitle,
          message: AppLocalizations.of(context).noValidOutboundsMessage,
        ),
      );
    }
  }

  Future<void> _showNoValidOutboundsDialog({
    required String title,
    required String message,
  }) async {
    if (_noValidOutboundsDialogVisible) {
      return;
    }
    final context = _navigatorKey.currentContext;
    if (context == null || !mounted) {
      return;
    }
    _noValidOutboundsDialogVisible = true;
    try {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(AppLocalizations.of(dialogContext).close),
            ),
          ],
        ),
      );
    } finally {
      _noValidOutboundsDialogVisible = false;
    }
  }

  Future<void> _showCoreStartFailedDialog(String message) async {
    if (_runtimeErrorDialogVisible) {
      return;
    }
    final context = _navigatorKey.currentContext;
    if (context == null || !mounted) {
      return;
    }
    _runtimeErrorDialogVisible = true;
    final l10n = AppLocalizations.of(context);
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.coreStartFailedTitle),
        content: Text(l10n.coreStartFailedMessage(message)),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(context).pop();
              unawaited(_showLogsPage());
            },
            child: Text(l10n.logsTitle),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.close),
          ),
        ],
      ),
    );
    _runtimeErrorDialogVisible = false;
  }

  Future<void> _maybeShowHwidDefaultNotice() async {
    if (_splitRoutingResetSession.pending ||
        _hwidNoticeDialogShowing ||
        !_ready ||
        !mounted) {
      return;
    }
    if (!(_onboardingCompleted && _legalAccepted)) {
      return;
    }
    final initialContext = _navigatorKey.currentContext;
    if (initialContext == null || !initialContext.mounted) {
      return;
    }
    _hwidNoticeDialogShowing = true;
    try {
      if (!_settings.hwidDefaultNoticeShown && _settings.sendHwidToProviders) {
        final l10n = AppLocalizations.of(initialContext);
        final acknowledged = await showDialog<bool>(
          context: initialContext,
          barrierDismissible: false,
          builder: (dialogContext) => AlertDialog(
            title: Text(l10n.hwidDefaultEnabledNoticeTitle),
            content: Text(l10n.hwidDefaultEnabledNoticeMessage),
            actions: [
              FilledButton(
                key: const ValueKey('hwid-default-notice-ok'),
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: Text(l10n.hwidDefaultEnabledNoticeAction),
              ),
            ],
          ),
        );
        if (acknowledged != true || !mounted) return;
        _applySettingsChange(_settings.acknowledgeHwidDefaultNotice);
        _lastAppliedSettingsState =
            (_lastAppliedSettingsState ?? _currentSettingsState()).copyWith(
              hwidDefaultNoticeShown: true,
            );
        await _persistState();
      }

      if (mounted && !_autoCheckNoticeAcknowledged) {
        final currentContext = _navigatorKey.currentContext;
        if (currentContext == null || !currentContext.mounted) {
          return;
        }
        final l10n = AppLocalizations.of(currentContext);
        final acknowledged = await showDialog<bool>(
          context: currentContext,
          barrierDismissible: false,
          builder: (dialogContext) => AlertDialog(
            title: Text(l10n.autoCheckDisabledNoticeTitle),
            content: Text(l10n.autoCheckDisabledNoticeMessage),
            actions: [
              FilledButton(
                key: const ValueKey('auto-check-notice-ok'),
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: Text(l10n.autoCheckDisabledNoticeAction),
              ),
            ],
          ),
        );
        if (acknowledged == true && mounted) {
          _applySettingsChange(_settings.acknowledgeAutoCheckNotice);
          _lastAppliedSettingsState =
              (_lastAppliedSettingsState ?? _currentSettingsState()).copyWith(
                autoCheckNoticeAcknowledged: true,
              );
          await _persistState();
        }
      }
    } finally {
      _hwidNoticeDialogShowing = false;
    }
  }

  void _applyGroupUpdates(RuntimeGroupsEvent event) {
    if (kDebugMode) {
      developer.Timeline.timeSync(
        'MeowClient._applyGroupUpdates',
        () => _applyGroupUpdatesImpl(event),
        arguments: <String, Object?>{'groups': event.groups.length},
      );
      return;
    }
    _applyGroupUpdatesImpl(event);
  }

  final _pendingRuntimeGroups = PendingRuntimeGroups();

  void _replayPendingRuntimeGroups() {
    if (!mounted ||
        !_connected ||
        _runtimeTransitionInProgress ||
        _activeSubscription?.outbounds.isNotEmpty != true) {
      return;
    }
    _replayNativeNetworkServerSelection();
    final event = _pendingRuntimeGroups.take(
      _runtimeOperations.nativeRuntimeGeneration,
      networkGeneration: _networkInterfaceGeneration,
    );
    if (event != null) _applyGroupUpdates(event);
  }

  void _applyGroupUpdatesImpl(RuntimeGroupsEvent event) {
    final rawGroups = event.groups;
    _recordGroupsDiagnostics(rawGroups.length);
    final eventNetworkGeneration = event.networkGeneration;
    final currentNetworkGeneration = _networkInterfaceGeneration;
    if (eventNetworkGeneration > 0 && currentNetworkGeneration > 0) {
      if (eventNetworkGeneration > currentNetworkGeneration) {
        // CommandGroup can publish synchronously from updateDefaultInterface,
        // before the network event queued immediately after it reaches Dart.
        _pendingRuntimeGroups.remember(event);
        return;
      }
      if (eventNetworkGeneration < currentNetworkGeneration) {
        AppLogStore.debug(
          'proxy',
          'discarded stale network groups snapshot networkGeneration='
              '$eventNetworkGeneration currentNetworkGeneration='
              '$currentNetworkGeneration',
        );
        return;
      }
    }
    final activeSubscription = _activeSubscription;
    if (mounted &&
        rawGroups.isNotEmpty &&
        _connectionPhase != AppConnectionPhase.stopping &&
        (_runtimeTransitionInProgress ||
            (_connected && activeSubscription?.outbounds.isNotEmpty != true))) {
      _pendingRuntimeGroups.remember(event);
      return;
    }
    if (activeSubscription == null || rawGroups.isEmpty || !mounted) {
      return;
    }
    var canonicalSelectedTag = '';
    for (final rawGroup in rawGroups) {
      if (rawGroup is Map && rawGroup['tag']?.toString() == 'select') {
        canonicalSelectedTag = rawGroup['selected']?.toString() ?? '';
        break;
      }
    }
    final diagnosticsWereReady = _runtimeOperations.diagnosticsReady;
    final accepted = _runtimeOperations.acceptGroupsSnapshot(
      nativeRuntimeGeneration: event.runtimeGeneration,
      selectedTag: canonicalSelectedTag,
    );
    if (!accepted) {
      AppLogStore.debug(
        'proxy',
        'discarded stale groups snapshot nativeGeneration='
            '${event.runtimeGeneration} currentGeneration='
            '${_runtimeOperations.nativeRuntimeGeneration}',
      );
      return;
    }
    if (event.runtimeGeneration > 0 &&
        event.runtimeGeneration == _runtimeOperations.nativeRuntimeGeneration &&
        eventNetworkGeneration > 0 &&
        eventNetworkGeneration == currentNetworkGeneration) {
      // CommandGroup can confirm a transport's new selector before the
      // service publishes the state event authorizing that server choice.
      _lastRuntimeGroupSelection = (
        profileId: activeSubscription.id,
        runtime: event.runtimeGeneration,
        network: eventNetworkGeneration,
        tag: canonicalSelectedTag.trim(),
      );
    }
    final diagnosticsBecameReady =
        !diagnosticsWereReady && _runtimeOperations.diagnosticsReady;
    _pendingRuntimeGroups.clear();
    final previousActiveOutboundTag = _connected
        ? _currentResolvedActiveOutboundTag()
        : null;
    final previousGroupSelections = Map<String, String>.of(
      _runtimeGroupSelections,
    );
    final previousLowestSelections = Map<String, String>.of(
      _runtimeLowestSelections,
    );
    _ensureActiveLookupCaches();

    final result = _proxyRuntime.applyGroupUpdates(
      ProxyRuntimeGroupUpdateInput(
        rawGroups: rawGroups,
        activeSubscription: activeSubscription,
        selectedProxyTag: _selectedProxyTag,
        pendingRuntimeSelectTag: _proxySelection.pendingRuntimeSelectTag,
        currentResolvedActiveOutboundTag: previousActiveOutboundTag,
        activeOutboundTags: _activeOutboundByTagLookup.keys.toSet(),
        latencySessionRunning: _latencyCoordinator.isRunning,
        shouldIgnoreLatencyResult: (tag, time) =>
            time < _networkLatencyHistoryNotBeforeSeconds ||
            _latencyCoordinator.shouldIgnoreGroupResult(tag, time),
        proxyCacheContainsTag: _proxyCacheContainsTag,
        visibleGroupProxyCacheMissingChild: _visibleGroupProxyCacheMissingChild,
      ),
    );
    if (!mapEquals(previousGroupSelections, _runtimeGroupSelections) ||
        !mapEquals(previousLowestSelections, _runtimeLowestSelections)) {
      _startupUrlTestSelectionEpoch++;
    }
    _forwardLatencyEvents(result.latencyEvents);
    // Group snapshots also carry individual measurements (including checks
    // initiated by the notification). They use the same freshness gate.
    _updateUrlTestProgressForTags(
      result.affectedProxyTags,
      completedTags: {for (final event in result.latencyEvents) event.tag},
    );
    if (!result.changed) {
      if (diagnosticsBecameReady) {
        _onRuntimeDiagnosticsReady();
      }
      return;
    }

    void applyRuntimeUpdates() {
      if (result.shouldClearRuntimeProxySelectionGuard) {
        if (!Platform.isAndroid ||
            _proxySelection.pendingRuntimeSelectionIsStartGuard) {
          _clearRuntimeProxySelectionGuard();
        }
      }
      if (result.requiresRootRebuild) {
        _applyRuntimeStateToDerivedCaches();
      } else {
        _publishProxyRuntimeVisualStatesForUrlTestTags(
          result.affectedProxyTags,
        );
      }
    }

    if (result.requiresRootRebuild) {
      setState(applyRuntimeUpdates);
    } else {
      applyRuntimeUpdates();
    }
    if (result.shouldRebuildProxyCache) {
      _rebuildDerivedCaches();
    }
    unawaited(_syncQuickSettingsTileLabel());
    if (_connected) {
      final nextActiveOutboundTag = _currentResolvedActiveOutboundTag();
      if (nextActiveOutboundTag != null &&
          nextActiveOutboundTag != previousActiveOutboundTag) {
        _scheduleActiveOutboundIpRefresh();
      }
      if (result.realOutboundRuntimeStateChanged) {
        _proxyLocationCoordinator.scheduleBestOutboundLocationRefresh();
      }
    }
    if (diagnosticsBecameReady) {
      _onRuntimeDiagnosticsReady();
    }
  }

  void _forwardLatencyEvents(List<ProxyRuntimeLatencyEvent> events) {
    if (!_latencyCoordinator.isRunning) {
      return;
    }
    for (final event in events) {
      _latencyCoordinator.handleGroupEvent(
        tag: event.tag,
        timeSeconds: event.timeSeconds,
        available: event.available,
      );
    }
  }

  void _onRuntimeDiagnosticsReady() {
    _syncLiveExclusionPolicy();
    AppLogStore.info(
      'runtime',
      'runtime diagnostics ready nativeGeneration='
          '${_runtimeOperations.nativeRuntimeGeneration} '
          'networkGeneration=$_networkInterfaceGeneration '
          'selected=$_selectedProxyTag',
    );
    _scheduleActiveOutboundIpRefresh();
    final nativeGeneration = _runtimeOperations.nativeRuntimeGeneration;
    if (nativeGeneration > 0 &&
        _startupGroupUrlTestNativeGeneration != nativeGeneration) {
      _startupGroupUrlTestNativeGeneration = nativeGeneration;
      _scheduleGroupUrlTest(
        reason: 'runtime_diagnostics_ready',
        delay: Duration.zero,
      );
    }
    if (_autoCheckServers) {
      final configuredTimeoutSeconds =
          _activeSubscription?.urlTestConfig.timeoutSeconds ??
          _urlTestTimeoutSeconds;
      final delay = startupLatencyDeadlineDelay(configuredTimeoutSeconds);
      final armed = _startupLatencyDeadline.armOnce(
        delay: delay,
        onExpired: _applyStartupLatencyDeadline,
      );
      if (armed) {
        AppLogStore.info(
          'latency',
          'startup URLTest deadline armed delayMs=${delay.inMilliseconds}',
        );
      }
    }
  }

  void _applyStartupLatencyDeadline() {
    if (!mounted ||
        !_autoCheckServers ||
        !_connected ||
        _runtimeTransitionInProgress ||
        !_runtimeOperations.diagnosticsReady) {
      AppLogStore.debug(
        'latency',
        'startup URLTest deadline skipped because runtime is not ready',
      );
      return;
    }
    if (_latencyCoordinator.capabilities.urlTestCompletionModel ==
        UrlTestCompletionModel.sessionEvents) {
      AppLogStore.debug(
        'latency',
        'startup URLTest deadline left untested servers pending',
      );
      return;
    }
    final affectedTags = _proxyRuntime
        .markMissingStartupMeasurementsUnavailable(
          _expectedLatencyTagsForSession(
            '',
          ).where((tag) => !_latencyCoordinator.isChecking(tag)),
        );
    AppLogStore.info(
      'latency',
      'startup URLTest deadline completed missing=${affectedTags.length}',
    );
    if (affectedTags.isEmpty) {
      return;
    }
    _publishProxyRuntimeVisualStatesForUrlTestTags(affectedTags);
    unawaited(_syncQuickSettingsTileLabel());
  }

  void _recordGroupsDiagnostics(int groupCount) {
    if (!kDebugMode) {
      return;
    }
    _groupsEventsSinceLastDiagnosticsLog++;
    final now = DateTime.now();
    final previous = _lastGroupsDiagnosticsLogAt;
    if (previous != null &&
        now.difference(previous) < const Duration(seconds: 5)) {
      return;
    }
    _lastGroupsDiagnosticsLogAt = now;
    debugPrint(
      'Meow diagnostics: groupsEvents=$_groupsEventsSinceLastDiagnosticsLog '
      'groups=$groupCount activeProxies=${_activeProxiesCache.length}',
    );
    _groupsEventsSinceLastDiagnosticsLog = 0;
  }

  Outbound? _currentResolvedActiveOutbound() {
    _ensureActiveLookupCaches();
    final visibleOutbounds = _activeVisibleOutboundsLookup;
    if (_activeOutboundByTagLookup.isEmpty) {
      return null;
    }
    if (isLowestProxyTag(_selectedProxyTag)) {
      return _lowestSelectedOutbound(lowestProxyTag, visibleOutbounds);
    }
    final selectedGroup = _subscriptionGroupForTag(_selectedProxyTag);
    if (selectedGroup != null) {
      return _selectedGroupOutbound(selectedGroup);
    }
    final selectedChain = _proxyChainForTag(_selectedProxyTag);
    if (selectedChain != null) {
      final target = _targetOutboundForProxyChain(selectedChain);
      if (target != null) {
        return target.copyWith(tag: selectedChain.tag);
      }
    }
    return _activeOutboundByTagLookup[_selectedProxyTag];
  }

  SubscriptionGroup? _subscriptionGroupForTag(String tag) {
    _ensureActiveLookupCaches();
    return _activeGroupByTagLookup[tag];
  }

  Outbound? _selectedGroupOutbound(SubscriptionGroup group) {
    final runtimeSelectedTag = resolveRuntimeGroupLeaf(
      _activeGroupByTagLookup,
      group.tag,
      _runtimeGroupSelections,
    );
    final outbound = _activeOutboundByTagLookup[runtimeSelectedTag];
    return outbound != null && isConcreteSubscriptionServer(outbound)
        ? outbound
        : null;
  }

  String? _currentResolvedActiveOutboundTag() {
    return _currentResolvedActiveOutbound()?.tag;
  }

  void _scheduleActiveOutboundIpRefresh({
    Duration delay = const Duration(milliseconds: 600),
    bool forceRefresh = false,
  }) {
    final externalLookupReady = _runtimeOperations.diagnosticsReady;
    if (!externalLookupReady) {
      AppLogStore.debug(
        'proxy',
        'external IP lookup deferred; resolving endpoint IP first',
      );
    }
    _activeProxyIpController.schedule(
      delay: delay,
      forceRefresh: forceRefresh,
      externalLookupReady: externalLookupReady,
      isConnected: () => _connected,
      isForegroundActive: () => _foregroundLifecycleActive,
      currentTarget: _currentActiveProxyIpTarget,
      networkUsable: (reason) => _networkInterfaceUsable(reason: reason),
      resolveEndpointIp: _resolveProxyEndpointIp,
      resolveExternalIp: _resolveActiveProxyIp,
      persistResult: _persistActiveProxyIpResult,
      onSnapshot: _publishActiveProxyIpSnapshot,
    );
  }

  void _refreshActiveProxyIp() {
    if (!_connected) {
      return;
    }
    _scheduleActiveOutboundIpRefresh(delay: Duration.zero, forceRefresh: true);
  }

  ActiveProxyIpTarget? _currentActiveProxyIpTarget() {
    if (Platform.isAndroid &&
        _connected &&
        (_proxySelection.hasPendingRuntimeSelection ||
            _proxySelection.runtimeSelectionUnconfirmed)) {
      return null;
    }
    final activeSubscription = _activeSubscription;
    _ensureActiveLookupCaches();
    final selectedTag = _selectedProxyTag.trim();
    final activeOutbound =
        isLowestProxyTag(selectedTag) ||
            _subscriptionGroupForTag(selectedTag) != null ||
            _proxyChainForTag(selectedTag) != null
        ? _currentResolvedActiveOutbound()
        : _activeOutboundByTagLookup[selectedTag];
    if (activeSubscription == null || activeOutbound == null) {
      return null;
    }
    final endpointHost = _normalizedProxyEndpointHost(activeOutbound.server);
    final literalEndpointIp = InternetAddress.tryParse(endpointHost)?.address;
    return ActiveProxyIpTarget(
      subscriptionId: activeSubscription.id,
      outboundTag: activeOutbound.tag,
      outboundIdentityKey: SubscriptionStore.outboundIdentityKey(
        activeOutbound.config,
      ),
      cachedIp: activeOutbound.info.externalIp?.trim(),
      cachedCountryCode: _normalizeCountryCode(
        activeOutbound.info.exitCountry ?? activeOutbound.info.country,
      ),
      endpointHost: endpointHost,
      endpointIp: literalEndpointIp,
      endpointCountryCode: _normalizeCountryCode(activeOutbound.info.country),
      hasCachedLocation: _hasResolvedExternalLocation(activeOutbound),
      operationGeneration: _runtimeOperations.diagnosticGeneration,
      networkGeneration: _networkInterfaceGeneration,
      profileToken: SubscriptionStore.latestPingWriteToken(
        activeSubscription.id,
      ),
    );
  }

  String _normalizedProxyEndpointHost(String rawHost) {
    final host = rawHost.trim();
    if (host.length >= 2 && host.startsWith('[') && host.endsWith(']')) {
      return host.substring(1, host.length - 1);
    }
    return host;
  }

  Future<String?> _resolveProxyEndpointIp(String host) async {
    final normalizedHost = _normalizedProxyEndpointHost(host);
    if (normalizedHost.isEmpty) {
      return null;
    }
    final literal = InternetAddress.tryParse(normalizedHost);
    if (literal != null) {
      return literal.address;
    }
    try {
      final addresses = await _singboxRuntime.resolveHostOnUnderlyingNetwork(
        host: normalizedHost,
        timeout: const Duration(seconds: 3),
      );
      return addresses.firstOrNull;
    } catch (error) {
      AppLogStore.debug('proxy', 'endpoint DNS lookup failed: $error');
      return null;
    }
  }

  Future<ActiveProxyIpResolveResult?> _resolveActiveProxyIp(
    String outboundTag,
  ) async {
    final subscription = _activeSubscription;
    final outbound = _currentResolvedActiveOutbound();
    if (subscription == null ||
        outbound == null ||
        outbound.tag != outboundTag) {
      return null;
    }
    final resolved = await _proxyLocationCoordinator.fetchExternalIpInfo(
      outboundTag: outboundTag,
      outboundIdentityKey: SubscriptionStore.outboundIdentityKey(
        outbound.config,
      ),
      highPriority: true,
      profileToken: SubscriptionStore.latestPingWriteToken(subscription.id),
    );
    if (resolved == null) {
      return null;
    }
    return ActiveProxyIpResolveResult(
      ip: resolved.ip,
      countryCode: resolved.countryCode,
    );
  }

  Future<void> _persistActiveProxyIpResult(
    ActiveProxyIpTarget target,
    ActiveProxyIpResolveResult result,
  ) async {
    final latestSubscription = _activeSubscription;
    final latestActiveOutbound = _currentResolvedActiveOutbound();
    if (latestSubscription == null ||
        latestSubscription.id != target.subscriptionId ||
        (target.profileToken != null &&
            !SubscriptionStore.isCurrentLatestPingWriteToken(
              target.subscriptionId,
              target.profileToken!,
            )) ||
        latestActiveOutbound == null ||
        latestActiveOutbound.tag != target.outboundTag ||
        SubscriptionStore.outboundIdentityKey(latestActiveOutbound.config) !=
            target.outboundIdentityKey) {
      return;
    }
    await _applyResolvedExternalIpInfos(
      subscriptionId: target.subscriptionId,
      resolvedByTag: {
        target.outboundTag: ResolvedExternalIpInfo(
          ip: result.ip,
          countryCode: result.countryCode,
          profileToken: target.profileToken,
        ),
      },
      expectedOutboundKeys: {target.outboundTag: target.outboundIdentityKey},
    );
  }

  Future<void> _applyResolvedExternalIpInfos({
    required String subscriptionId,
    required Map<String, ResolvedExternalIpInfo> resolvedByTag,
    required Map<String, String> expectedOutboundKeys,
    bool retryAllowed = true,
  }) async {
    if (resolvedByTag.isEmpty ||
        !_connected ||
        !mounted ||
        _markAllServersRussia) {
      return;
    }
    final latestSubscription = _activeSubscription;
    if (latestSubscription == null || latestSubscription.id != subscriptionId) {
      return;
    }
    final profileToken = SubscriptionStore.latestPingWriteToken(subscriptionId);
    _ensureActiveLookupCaches();
    final updates = <String, OutboundInfo>{};
    for (final entry in resolvedByTag.entries) {
      if (entry.value.profileToken != null &&
          !identical(entry.value.profileToken, profileToken)) {
        continue;
      }
      final outbound = _activeOutboundByTagLookup[entry.key];
      if (outbound == null ||
          expectedOutboundKeys[entry.key] !=
              SubscriptionStore.outboundIdentityKey(outbound.config)) {
        continue;
      }
      final resolved = entry.value;
      final legacyLocationStoredInCountry =
          outbound.info.exitCountry == null &&
          (outbound.info.externalIp?.trim().isNotEmpty ?? false);
      final inferredSourceCountry = legacyLocationStoredInCountry
          ? SubscriptionStore.inferCountryCodeFromName(outbound.name)
          : null;
      final sourceCountry = inferredSourceCountry ?? outbound.info.country;
      final nextExitCountry = resolved.countryCode ?? outbound.info.exitCountry;
      final nextInfo = outbound.info.copyWith(
        externalIp: resolved.ip,
        country: sourceCountry,
        exitCountry: nextExitCountry,
      );
      if (nextInfo.externalIp == outbound.info.externalIp &&
          nextInfo.country == outbound.info.country &&
          nextInfo.exitCountry == outbound.info.exitCountry) {
        continue;
      }
      updates[outbound.tag] = nextInfo;
    }
    if (updates.isEmpty) return;
    final replacement = await replaceProxyMetadataInBackground(
      latestSubscription,
      updates,
    );
    if (!mounted || !_connected || _markAllServersRussia) return;
    if (!SubscriptionStore.isCurrentLatestPingWriteToken(
      subscriptionId,
      profileToken,
    )) {
      return;
    }
    if (!identical(_activeSubscription, latestSubscription)) {
      if (retryAllowed && _activeSubscription?.id == subscriptionId) {
        await _applyResolvedExternalIpInfos(
          subscriptionId: subscriptionId,
          resolvedByTag: resolvedByTag,
          expectedOutboundKeys: expectedOutboundKeys,
          retryAllowed: false,
        );
      }
      return;
    }
    final updatedSubscription = replacement.subscription;
    final changedTags = updates.keys.toSet();
    final previousExclusions = _userExcludedTags;
    // Composition did not change. Swap the worker-built metadata indexes and
    // notify only affected rows instead of rebuilding the full proxy catalog.
    _subscriptions = _replaceSubscription(updatedSubscription);
    _syncLiveExclusionPolicy();
    _activeLookupSubscription = updatedSubscription;
    _activeOutboundByTagLookup = replacement.outboundByTag;
    if (!setEquals(previousExclusions, _userExcludedTags)) {
      _rebuildDerivedCaches();
    }
    _publishProxyRuntimeVisualStatesForUrlTestTags(changedTags);
    _applyRuntimeStateToDerivedCaches();
    final sourceCountriesByTag = <String, String?>{
      for (final entry in updates.entries) entry.key: entry.value.country,
    };
    await SubscriptionStore.saveOutboundRuntimeInfoInBackground(
      updatedSubscription.id,
      expectedProfileToken: profileToken,
      externalInfos: {
        for (final entry in resolvedByTag.entries)
          if (changedTags.contains(entry.key))
            entry.key: {
              'external_ip': entry.value.ip,
              'source_country': sourceCountriesByTag[entry.key],
              'exit_country': entry.value.countryCode,
            },
      },
      expectedOutboundKeys: expectedOutboundKeys,
    );
  }

  Future<void> _resolveVisibleProxyLocation(
    String outboundTag,
    ValueGetter<bool> isVisible,
  ) async {
    final tag = outboundTag.trim();
    if (tag.isEmpty ||
        !_connected ||
        !_foregroundLifecycleActive ||
        !mounted ||
        _markAllServersRussia) {
      return;
    }
    (_visibleProxyLocationInterests[tag] ??= []).add(isVisible);
    if (!_visibleProxyLocationLookups.add(tag)) return;
    try {
      final subscription = _activeSubscription;
      if (subscription == null) {
        return;
      }
      _ensureActiveLookupCaches();
      final outbound = _activeOutboundByTagLookup[tag];
      if (outbound == null ||
          outbound.info.deleted ||
          _hasResolvedExternalLocation(outbound)) {
        return;
      }
      final outboundIdentityKey = SubscriptionStore.outboundIdentityKey(
        outbound.config,
      );
      final profileToken = SubscriptionStore.latestPingWriteToken(
        subscription.id,
      );
      final resolved = await _proxyLocationCoordinator.fetchExternalIpInfo(
        outboundTag: tag,
        outboundIdentityKey: outboundIdentityKey,
        profileToken: profileToken,
        shouldStart: () =>
            _connected &&
            _foregroundLifecycleActive &&
            (_visibleProxyLocationInterests[tag]?.any(
                  (interest) => interest(),
                ) ??
                false),
      );
      if (resolved == null ||
          !mounted ||
          !SubscriptionStore.isCurrentLatestPingWriteToken(
            subscription.id,
            profileToken,
          )) {
        return;
      }
      _visibleLocationResultBatcher.add(
        subscriptionId: subscription.id,
        outboundTag: tag,
        info: resolved,
        outboundIdentityKey: outboundIdentityKey,
      );
    } finally {
      _visibleProxyLocationLookups.remove(tag);
      _visibleProxyLocationInterests.remove(tag);
    }
  }

  List<Outbound> _bestOutboundsForLocationLookup() {
    _ensureActiveLookupCaches();
    final outbounds = _activeVisibleOutboundsLookup
        .where(
          (outbound) =>
              !_unavailableLatencyTags.contains(outbound.tag) &&
              !_proxyRuntime.isLatencyInvalidated(outbound.tag) &&
              _effectiveOutboundLatency(outbound) != null,
        )
        .toList(growable: false);
    outbounds.sort((left, right) {
      final leftLatency = _effectiveOutboundLatency(left) ?? (1 << 30);
      final rightLatency = _effectiveOutboundLatency(right) ?? (1 << 30);
      if (leftLatency != rightLatency) {
        return leftLatency.compareTo(rightLatency);
      }
      return left.name.compareTo(right.name);
    });
    return outbounds;
  }

  bool _hasResolvedExternalLocation(Outbound outbound) {
    return hasResolvedOutboundExitLocation(
      outbound,
      markAllServersRussia: _markAllServersRussia,
    );
  }

  String _normalizeCountryCode(String? countryCode) =>
      ResolvedExternalIpInfo.normalizeCountryCode(countryCode);

  String _displayOutboundCountry(Outbound outbound) {
    return outboundDisplayCountryCode(
      outbound,
      markAllServersRussia: _markAllServersRussia,
    );
  }

  String? _securityLabel(Map<String, dynamic> config) {
    final tls = config['tls'];
    if (tls is Map) {
      final reality = tls['reality'];
      if (reality is Map && reality['enabled'] == true) {
        return 'REALITY';
      }
      if (tls['enabled'] == true) {
        return 'TLS';
      }
    }

    final security = (config['security'] as String?)?.trim();
    if (security == null ||
        security.isEmpty ||
        security.toLowerCase() == 'none') {
      return null;
    }
    return security.toUpperCase();
  }

  String? _transportLabel(Map<String, dynamic> config) {
    final transport = config['transport'];
    if (transport is Map) {
      final type = (transport['type'] as String?)?.trim();
      if (type != null && type.isNotEmpty) {
        return type.toUpperCase();
      }
    }
    return null;
  }

  String _endpointLabel(Outbound outbound) {
    if (outbound.server.isEmpty) {
      return outbound.tag;
    }
    if (outbound.port <= 0) {
      return outbound.server;
    }
    return '${outbound.server}:${outbound.port}';
  }

  Subscription _withSelectedOutbound(Subscription subscription, String tag) {
    return _proxySelection.withSelectedOutbound(subscription, tag);
  }

  List<Subscription> _replaceSubscription(Subscription updated) {
    return _proxySelection.replaceSubscription(_subscriptions, updated);
  }

  Widget _buildHomePresentation(
    BuildContext context, {
    ProxyPanelMetrics? panelMetrics,
    ValueChanged<String?>? openProxies,
  }) {
    final activeSubscription = _activeSubscription;
    final canRefreshActiveSubscription =
        activeSubscription?.hasRefreshableSources ?? false;
    return HomePresentationBuilder(
      data: HomePresentationData(
        connected: _connected,
        connecting: _connectionBusy,
        resolvingProxy: _resolvingLowestProxy,
        connectionStatusLabel: _connectionButtonStatusLabel(context),
        activeProfile: _activeProfile,
        activeProxy: _displayProxy,
        serverConnectionInfo: _currentServerConnectionInfo(),
        serverConnectionListenable: _serverConnectionInfo,
        runtimeStates: _proxyRuntimeVisualStates,
        hideServerIp: _hideServerIp,
        hapticEnabled: _hapticEnabled,
        trafficAvailable: _appTrafficMonitor.trafficAvailable,
        downlinkBytesPerSecond: _appTrafficMonitor.downlinkBytesPerSecond,
        uplinkTotalBytes: _appTrafficMonitor.uplinkTotalBytes,
        downlinkTotalBytes: _appTrafficMonitor.downlinkTotalBytes,
        trafficListenable: _appTrafficMonitor.trafficUiSnapshotNotifier,
        activeProfileRefreshing: _activeProfileRefreshInFlight,
        showActiveProfileRefreshAction: activeSubscription != null,
        brandName: 'Etonify',
        versionLabel: _clientVersionLabel,
        prereleaseVersion: AppUpdateService.isPrereleaseVersion(
          _clientVersionLabel,
        ),
      ),
      callbacks: HomePresentationCallbacks(
        openProxies: openProxies == null ? null : () => openProxies(null),
        openProxyGroup: activeSubscription?.showGroupMembers == true
            ? openProxies
            : null,
        toggleConnection: () => unawaited(
          _vpnLifecycleCommands.toggle(source: 'home.connection_button'),
        ),
        refreshLatency: () => unawaited(_runActiveProxyUrlTest()),
        refreshActiveProxyIp: _refreshActiveProxyIp,
        openSubscriptions: _showSubscriptionsPage,
        addSubscription: () => _showSubscriptionsPage(openAddOnStart: true),
        openSettings: _showSettingsPage,
        openChangelog: () => unawaited(_showChangelogPage()),
        openTrafficDashboard: () => unawaited(_showTrafficDashboard()),
        openServerInfo: () =>
            unawaited(_showTrafficDashboard(serverNetworkFirst: true)),
        refreshActiveSubscription: canRefreshActiveSubscription
            ? _refreshActiveSubscription
            : null,
      ),
    ).build(
      panelMetrics: panelMetrics,
      tabbed: openProxies != null,
      bottomNavigationStyle: _settings.bottomNavigationStyle,
      navigationBottomInset: FloatingNavigationInsets.of(context),
    );
  }

  Widget _buildProxiesPresentation(
    BuildContext context, {
    ProxyPanelMetrics? panelMetrics,
    ValueListenable<ProxyPanelMetrics>? panelMetricsListenable,
    ScrollController? scrollController,
    ProxyPanelGestures? panelGestures,
    bool browserMode = false,
    bool browserActive = true,
    ({int serial, String? groupTag})? browserRequest,
    VoidCallback? onBackAtRoot,
  }) {
    final profile = _activeSubscription;
    return ProxiesPresentationBuilder(
      data: ProxiesPresentationData(
        profileId: _activeProfileId,
        pinnedProxyTags: profile?.proxyPins.keys.toSet() ?? const {},
        proxies: _activeProxies,
        groupChildrenByTag: _activeGroupChildrenByTag,
        showGroupMembers: profile?.showGroupMembers ?? false,
        selectedTag: _selectedProxyTag,
        activeProxy: _displayProxy,
        hideActiveProxyIp: _hideServerIp,
        connected: _connected,
        serverCount: _activeProfileCache?.outboundsCount ?? 0,
        topLevelProxyCount: _activeTopLevelProxiesCount,
        urlTestInFlight: _urlTestInFlight,
        urlTestInFlightListenable: _urlTestInFlightNotifier,
        urlTestProgressListenable: _urlTestProgressNotifier,
        hapticEnabled: _hapticEnabled,
        trafficAvailable: _appTrafficMonitor.trafficAvailable,
        downlinkBytesPerSecond: _appTrafficMonitor.downlinkBytesPerSecond,
        uplinkTotalBytes: _appTrafficMonitor.uplinkTotalBytes,
        downlinkTotalBytes: _appTrafficMonitor.downlinkTotalBytes,
        trafficListenable: _appTrafficMonitor.trafficUiSnapshotNotifier,
        initialSort: _proxySort,
        hideUnavailable: _settings.proxyHideUnavailable,
        hideProxyChains: _settings.hideProxyChains,
        hasProxyExclusions: _exclusionsFor(
          _activeSubscription,
        ).hasActiveExclusions,
        progressiveBlurEnabled: _effectiveProgressiveBlurEnabled,
        runtimeStates: _proxyRuntimeVisualStates,
        proxyListLoading:
            _fullProxyListCacheRequested && !_fullProxyListCacheReady,
        catalogReady:
            !browserMode ||
            _activeProfileCache == null ||
            _fullProxyListCacheReady,
      ),
      callbacks: ProxiesPresentationCallbacks(
        editExclusions: _activeSubscription == null
            ? null
            : () => unawaited(_showProxyExclusions()),
        addProxy: _activeProfileId.isEmpty
            ? null
            : () => _showSubscriptionsPage(
                openAddOnStart: true,
                targetProfileId: _activeProfileId,
              ),
        changeSort: _setProxySort,
        changeHideUnavailable: _setProxyHideUnavailable,
        selectProxy: _selectProxy,
        runUrlTest: _runUrlTest,
        runProxyUrlTest: _runProxyUrlTest,
        resolveVisibleProxyLocation: (tag, isVisible) =>
            unawaited(_resolveVisibleProxyLocation(tag, isVisible)),
        refreshActiveProxyIp: _refreshActiveProxyIp,
        outboundForTag: _outboundForProxyTag,
        changeProxyPin: profile == null
            ? null
            : (tag, pinned) => _setProxyPinned(profile, tag, pinned),
        onLocalListChanged: (id) {
          if (!mounted) return;
          if (id == _activeProfileId) {
            unawaited(
              _reloadSubscriptions(
                preferredProxyTag: _selectedProxyTag,
                applyRuntime: _runtimeActiveOrRequested,
              ).catchError((Object error) {
                AppLogStore.warning(
                  'subscription',
                  'Local list reload failed: ${error.runtimeType}',
                );
              }),
            );
            return;
          }
          final updated = SubscriptionStore.getMetadata(id);
          if (updated != null) {
            _subscriptions = _replaceSubscription(updated);
          }
        },
        loadProxyChainTargetSources: _loadProxyChainTargetSources,
        loadProxyChainTargetsForSource: _loadProxyChainTargetsForSource,
        addProxyChain: _addProxyChain,
        changeProxyChainDetour: _changeProxyChainDetour,
        renameProxyChain: _renameProxyChain,
        removeProxyChain: _removeProxyChain,
        isProxyChainTag: _isProxyChainTag,
        proxyChainForTag: _proxyChainForTag,
        changeHideActiveProxyIp: _setHideServerIp,
      ),
    ).build(
      browserMode: browserMode,
      browserActive: browserActive,
      browserRequest: browserRequest,
      onBackAtRoot: onBackAtRoot,
      panelMetrics: panelMetrics,
      panelMetricsListenable: panelMetricsListenable,
      scrollController: scrollController,
      panelGestures: panelGestures,
    );
  }

  void _updateDynamicColorSchemes(
    ColorScheme? lightDynamic,
    ColorScheme? darkDynamic,
  ) {
    if (lightDynamic == _dynamicLightScheme &&
        darkDynamic == _dynamicDarkScheme) {
      return;
    }
    _dynamicLightScheme = lightDynamic;
    _dynamicDarkScheme = darkDynamic;
    if (_accentColorHex == 'default') {
      _refreshThemeCache();
    }
  }

  Widget _buildAppHome() {
    if (_ready &&
        _onboardingCompleted &&
        _legalAccepted &&
        defaultTargetPlatform == TargetPlatform.android &&
        _settings.homeNavigationMode == HomeNavigationMode.tabs) {
      return TabbedHomeShell(
        bottomNavigationStyle: _settings.bottomNavigationStyle,
        settingsBuilder: _buildSettingsPresentation,
        effectsEnabled: _effectiveProgressiveBlurEnabled,
        homeBuilder: (context, openProxies) =>
            _buildHomePresentation(context, openProxies: openProxies),
        proxiesBuilder: (context, active, back, request) =>
            _buildProxiesPresentation(
              context,
              browserMode: true,
              browserActive: active,
              browserRequest: request,
              onBackAtRoot: back,
            ),
        onTabChanged: (proxies) => _proxyPanelOpen = proxies,
        onProxiesRequested: () {
          _tabbedProxyListRetained = true;
          _cancelScheduledProxyListCacheRelease();
          unawaited(() async {
            final hydrated =
                await _ensureActiveSubscriptionHydratedForRuntime();
            if (mounted && hydrated && _tabbedProxyListRetained) {
              _ensureFullProxyListCache();
            }
          }());
        },
      );
    }
    return ProxyPanelShell(
      ready: _ready,
      onboardingCompleted: _onboardingCompleted && _legalAccepted,
      loading: const Scaffold(
        key: ValueKey('loading'),
        body: Center(child: AppLoadingIndicator(size: 48, contained: true)),
      ),
      welcome: _onboardingCompleted
          ? LegalConsentPage(
              key: const ValueKey('legal-consent'),
              requiredVersion: _requiredLegalVersion,
              onAccept: _acceptLegalDocuments,
            )
          : WelcomePage(
              key: const ValueKey('welcome'),
              onContinue: _completeOnboarding,
              brandName: 'Etonify',
              versionLabel: _clientVersionLabel,
            ),
      visibleRows: _proxyPanelVisibleRows(),
      hasActiveProfile: _activeProfileCache != null,
      resetListKey: '$_activeProfileId:$_proxyPanelResetGeneration',
      onInteractionActiveChanged: (active) {
        if (_proxyPanelInteractionActive == active) {
          return;
        }
        setState(() {
          _proxyPanelInteractionActive = active;
        });
      },
      onOpenRequested: () {
        _proxyPanelOpen = true;
        _cancelScheduledProxyListCacheRelease();
      },
      onOpened: () {
        if (!_proxyPanelOpen) {
          return;
        }
        unawaited(() async {
          final hydrated = await _ensureActiveSubscriptionHydratedForRuntime();
          if (mounted && hydrated && _proxyPanelOpen) {
            _ensureFullProxyListCache();
          }
        }());
      },
      onClosed: () {
        _proxyPanelOpen = false;
        _scheduleProxyListCacheRelease();
      },
      homeBuilder: (context, metrics) =>
          _buildHomePresentation(context, panelMetrics: metrics),
      sheetBuilder:
          (context, metrics, metricsListenable, scrollController, gestures) =>
              _buildProxiesPresentation(
                context,
                panelMetrics: metrics,
                panelMetricsListenable: metricsListenable,
                scrollController: scrollController,
                panelGestures: gestures,
              ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Keep the root subscription surface deliberately narrow. High-frequency
    // traffic and proxy visual updates are handled by ValueNotifier-based
    // stores below, so the whole app shell should only rebuild for values that
    // actually affect its configuration or the currently selected runtime.
    ref.watch(
      appSettingsProvider.select(
        (snapshot) => snapshot.controller.themePreference,
      ),
    );
    ref.watch(
      appSettingsProvider.select((snapshot) => snapshot.controller.localeCode),
    );
    ref.watch(
      appSettingsProvider.select(
        (snapshot) => snapshot.controller.hapticEnabled,
      ),
    );
    ref.watch(
      subscriptionCatalogProvider.select((state) => state.catalogRevision),
    );
    ref.watch(
      subscriptionCatalogProvider.select((state) => state.activeProfileId),
    );
    ref.watch(
      subscriptionCatalogProvider.select((state) => state.selectedProxyTag),
    );
    ref.watch(
      subscriptionCatalogProvider.select(
        (state) => state.activeProfileRefreshing,
      ),
    );
    ref.watch(
      vpnRuntimeStateProvider.select(
        (state) => (state.phase, state.retryScheduled, state.networkUsable),
      ),
    );
    return AppRootShell(
      navigatorKey: _navigatorKey,
      lightTheme: _lightTheme,
      darkTheme: _themePreference == AppThemePreference.amoled
          ? _amoledTheme
          : _darkTheme,
      themeMode: _themeMode,
      locale: _locale,
      progressiveBlurEnabled: _effectiveProgressiveBlurEnabled,
      hapticEnabled: _hapticEnabled,
      wrapNavigator: Platform.isAndroid
          ? (navigator) => AppUpdatePromptHost(
              offer: _appUpdateOffer,
              service: _appUpdateService,
              navigatorKey: _navigatorKey,
              installMode: _updateInstallMode,
              install: _installOfferedUpdate,
              child: navigator,
            )
          : null,
      home: _storageBootstrapFailed
          ? WindowsStorageErrorScreen(onRetry: _retryWindowsStorage)
          : _buildAppHome(),
      onDynamicColorSchemesChanged: _updateDynamicColorSchemes,
    );
  }
}

Future<TrafficRoutePreview> _inspectCompiledTrafficRoute(
  ({
    String target,
    Map<String, dynamic> config,
    Map<int, TrafficRuleOverride> customRouteRules,
    Map<int, TrafficRuleOverride> customDnsRules,
  })
  request,
) => TrafficRouteInspector.inspect(
  target: request.target,
  config: request.config,
  customRouteRules: request.customRouteRules,
  customDnsRules: request.customDnsRules,
);

class _LocalizedSubscriptionError implements Exception {
  const _LocalizedSubscriptionError(this.message);

  final String message;

  @override
  String toString() => message;
}
