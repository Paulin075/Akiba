import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/report/report_scheduler.dart';
import '../../core/sms/pending_sms_store.dart';
import '../../core/sms/sms_bridge.dart';
import '../../core/sms/sms_entry_intent.dart';
import '../../core/sms/sms_parser.dart';
import '../../core/state/akiba_data_revision.dart';
import '../../core/state/akiba_l10n.dart';
import '../../core/state/akiba_settings.dart';
import '../../core/state/masked_amounts.dart';
import '../../core/theme/akiba_colors.dart';
import '../../core/theme/akiba_tokens.dart';
import '../../core/theme/akiba_typography.dart';
import '../../core/widgets/akiba_bottom_bar.dart';
import '../../core/widgets/akiba_side_actions.dart';
import '../../data/akiba_store.dart';
import '../analysis/analysis_screen.dart';
import '../assistant/assistant_sheet.dart';
import '../dashboard/dashboard_screen.dart';
import '../portfolio/portfolio_screen.dart';
import '../profile/profile_screen.dart';
import '../quick_entry/quick_entry.dart';
import '../sms/sms_notifications_page.dart';

/// Coquille de navigation AKIBA.
///
/// Assemble les trois éléments de structure imposés :
/// - une barre de navigation basse pleine largeur, non flottante ;
/// - le bouton cochon sur le côté droit, au-dessus de la barre ;
/// - la petite icône Assistant IA juste au-dessus du cochon.
///
/// Elle porte le masquage des montants et le signal de rafraîchissement.
class AkibaShell extends StatefulWidget {
  const AkibaShell({
    super.key,
    required this.store,
    required this.settings,
    required this.onReplayOnboarding,
  });

  final AkibaStore store;
  final AkibaSettings settings;
  final VoidCallback onReplayOnboarding;

  @override
  State<AkibaShell> createState() => _AkibaShellState();
}

class _AkibaShellState extends State<AkibaShell> with WidgetsBindingObserver {
  int _index = 0;
  final ValueNotifier<bool> _masked = ValueNotifier<bool>(false);

  /// Segment demandé au portefeuille : 2 = Épargne (coffres).
  final ValueNotifier<int> _portfolioSegment = ValueNotifier<int>(0);
  final AkibaDataRevision _revision = AkibaDataRevision();

  /// Nombre d'extraits SMS encore à confirmer (pastille de l'accueil).
  final ValueNotifier<int> _pendingSms = ValueNotifier<int>(0);

  /// Version de la file SMS : elle change dès que le **contenu** de la file
  /// change, et pas seulement son nombre. La page Notifications se recharge
  /// sur cette valeur, donc une entrée remplacée par une autre reste visible.
  final ValueNotifier<int> _queueVersion = ValueNotifier<int>(0);

  /// Empreinte de la file au dernier rafraîchissement : évite de recharger la
  /// page pour rien quand rien n'a bougé.
  String _queueFingerprint = '';

  StreamSubscription<SmsBatch>? _smsSubscription;

  /// Empêche deux relectures simultanées de la boîte de réception (démarrage
  /// et retour au premier plan peuvent se chevaucher).
  bool _smsSyncRunning = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // SMS détecté quand l'application était fermée : le texte attend dans
    // l'Intent de la notification, on le relit après la première image.
    // La file persistée est aussi relue, même si la notification système a
    // été effacée, et la boîte de réception rattrape le message.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_syncSms());
      // Rapport de fin de mois : premier lancement du mois suivant, en local.
      ReportScheduler.maybeGenerate(
        store: widget.store,
        settings: widget.settings,
      );
    });
    // SMS reçu pendant que l'application tourne : le récepteur prévient ici,
    // même si la notification n'est pas touchée (elle peut être effacée).
    _smsSubscription = SmsBridge.messages.listen((SmsBatch batch) async {
      await _addBatch(batch);
      if (batch.open && mounted) setState(() => _index = 4);
      // Un autre SMS a pu arriver sans que sa notification soit touchée : la
      // boîte est relue après l'affichage de la page.
      unawaited(_syncSms());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Retour au premier plan sans avoir touché la notification : le SMS est
    // resté dans la boîte de réception du téléphone. On le relit pour que
    // l'opération apparaisse quand même dans la page Notifications.
    if (state == AppLifecycleState.resumed) unawaited(_syncSms());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _smsSubscription?.cancel();
    _masked.dispose();
    _portfolioSegment.dispose();
    _pendingSms.dispose();
    _queueVersion.dispose();
    _revision.dispose();
    super.dispose();
  }

  /// Relecture complète : file native (récepteur Android), puis messages de la
  /// boîte de réception arrivés depuis le dernier scan quand `READ_SMS` est
  /// accordé, puis mise à jour de la file affichée.
  Future<void> _syncSms() async {
    if (_smsSyncRunning) return;
    _smsSyncRunning = true;
    try {
      await _consumePendingSms();
      await _importRecentSms();
      await _refreshPendingSms();
    } finally {
      _smsSyncRunning = false;
    }
  }

  /// Vide la file native chiffrée (SMS reçus application fermée, ou dont la
  /// notification a été effacée). Elle ne dépend ni de `READ_SMS` ni d'un
  /// appui sur la notification : c'est le filet de sécurité principal.
  Future<void> _consumePendingSms() async {
    final SmsBatch batch = await SmsBridge.consumePending();
    if (batch.isEmpty) return;
    await _addBatch(batch);
    if (batch.open && mounted) setState(() => _index = 4);
  }

  /// Met chaque texte du lot dans la file de validation (aucune écriture
  /// comptable, déduplication par `PendingSmsStore`).
  Future<void> _addBatch(SmsBatch batch) async {
    for (final String body in batch.bodies) {
      await _onSms(body, fromNotification: true);
    }
  }

  /// Relit la file persistée, met à jour la pastille et la version de file.
  ///
  /// La version ne se déduit pas du nombre d'entrées : une entrée remplacée
  /// par une autre (même compte) doit aussi faire recharger la page.
  Future<List<PendingSms>> _refreshPendingSms() async {
    final List<PendingSms> queue = await PendingSmsStore.load(widget.store);
    if (_pendingSms.value != queue.length) _pendingSms.value = queue.length;
    final String fingerprint = queue
        .map((PendingSms item) => item.id)
        .join('|');
    if (fingerprint != _queueFingerprint) {
      _queueFingerprint = fingerprint;
      _queueVersion.value++;
    }
    return queue;
  }

  Future<void> _openNotifications() async {
    // La page s'ouvre tout de suite avec la file déjà connue : personne
    // n'attend la lecture de la boîte de réception. La resynchronisation
    // vient ensuite, et la version de file recharge l'affichage si un SMS a
    // été ajouté entre-temps.
    if (mounted && _index != 4) setState(() => _index = 4);
    await _syncSms();
  }

  void _selectTab(int index) {
    if (index == 4) {
      unawaited(_openNotifications());
      return;
    }
    setState(() => _index = index);
  }

  /// [fromNotification] : le SMS vient du filtre financier natif (notification
  /// touchée). Il est alors toujours mis dans la file, même si l'analyse Dart
  /// n'ose pas trancher le sens : la personne doit pouvoir le voir et choisir,
  /// plutôt que d'ouvrir une page vide. Aucune écriture comptable ici.
  Future<void> _onSms(String body, {bool fromNotification = false}) async {
    if (!mounted) return;
    if (!fromNotification && !SmsDetector.isFinancialSms(body)) return;
    // Sans montant lisible, la fiche ne serait qu'une coquille vide.
    if (SmsParser.parseOne(body) == null) return;
    await PendingSmsStore.add(widget.store, body);
    await _refreshPendingSms();
  }

  /// M13 : ne rattrape que les messages arrivés depuis la dernière lecture.
  /// Au premier lancement après cette mise à jour, le point de départ est
  /// maintenant : l'historique déjà présent dans la boîte n'est pas importé.
  Future<void> _importRecentSms() async {
    if (!SmsBridge.supported) return;
    if (!await SmsBridge.canReadSms()) return;
    final DateTime scanStarted = DateTime.now();
    final String previousRaw = widget.settings.raw('m13_last_scan_at');
    final DateTime? previousScan = DateTime.tryParse(previousRaw);
    if (previousScan == null) {
      await widget.settings.set('m13_seen_sms', '');
      await widget.settings.set(
        'm13_last_scan_at',
        scanStarted.toUtc().toIso8601String(),
      );
      return;
    }
    final List<Map<String, Object?>> rows = await SmsBridge.readRecent();
    final List<Map<String, Object?>> chronological = rows.reversed.toList();
    for (final Map<String, Object?> row in chronological) {
      final String body = '${row['body'] ?? ''}'.trim();
      final String sender = '${row['sender'] ?? ''}'.trim();
      final String candidate = body.isNotEmpty &&
              !SmsDetector.isFinancialSms(body) &&
              sender.isNotEmpty
          ? '$sender\n$body'
          : body;
      final Object? rawDate = row['date'];
      final int? timestamp = (rawDate as num?)?.toInt();
      if (timestamp == null ||
          DateTime.fromMillisecondsSinceEpoch(
            timestamp,
          ).isBefore(previousScan)) {
        continue;
      }
      if (SmsDetector.isFinancialSms(candidate)) {
        await PendingSmsStore.add(
          widget.store,
          candidate,
          receivedAt: DateTime.fromMillisecondsSinceEpoch(timestamp),
        );
      }
    }
    await widget.settings.set(
      'm13_last_scan_at',
      scanStarted.toUtc().toIso8601String(),
    );
    if (mounted) {
      await _refreshPendingSms();
    }
  }

  Future<void> _openEntry({QuickEntryMode mode = QuickEntryMode.expense}) {
    return openQuickEntry(
      context,
      store: widget.store,
      revision: _revision,
      mode: mode,
    );
  }

  void _openSavings() {
    _portfolioSegment.value = 2;
    setState(() => _index = 2);
  }

  Future<void> _openAssistant({bool listen = false}) {
    return openAssistant(
      context,
      store: widget.store,
      revision: _revision,
      masked: _masked.value,
      settings: widget.settings,
      listen: listen,
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaskedAmounts(
      notifier: _masked,
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: Stack(
            children: <Widget>[
              Positioned.fill(
                child: Column(
                  children: <Widget>[
                    if (widget.settings.simulationMode)
                      const _SimulationBanner(),
                    Expanded(
                      child: IndexedStack(
                        index: _index,
                        children: <Widget>[
                          DashboardScreen(
                            store: widget.store,
                            revision: _revision,
                            pendingSms: _pendingSms,
                            onOpenNotifications: _openNotifications,
                            onSeeAllMovements: () => setState(() => _index = 2),
                            onOpenAccounts: () => setState(() => _index = 2),
                            onOpenSavings: _openSavings,
                            onOpenAssistant: _openAssistant,
                          ),
                          AnalysisScreen(
                            store: widget.store,
                            revision: _revision,
                          ),
                          PortfolioScreen(
                            store: widget.store,
                            revision: _revision,
                            segmentRequest: _portfolioSegment,
                          ),
                          ProfileScreen(
                            store: widget.store,
                            settings: widget.settings,
                            revision: _revision,
                            onReplayOnboarding: widget.onReplayOnboarding,
                          ),
                          ValueListenableBuilder<int>(
                            valueListenable: _queueVersion,
                            builder: (BuildContext context, int version, _) =>
                                SmsNotificationsPage(
                                  key: const ValueKey<String>(
                                    'sms-notifications',
                                  ),
                                  store: widget.store,
                                  revision: _revision,
                                  masked: _masked,
                                  queueVersion: version,
                                  onQueueChanged: _refreshPendingSms,
                                ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Positioned(
                right: AkibaSpacing.lg,
                bottom: AkibaSpacing.lg,
                child: AkibaSideActions(
                  onAdd: () => _openEntry(),
                  onLongPressAdd: () => _openAssistant(listen: true),
                  onAssistant: _openAssistant,
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: AkibaBottomBar(
          currentIndex: _index,
          onSelected: _selectTab,
        ),
      ),
    );
  }
}

class _SimulationBanner extends StatelessWidget {
  const _SimulationBanner();

  @override
  Widget build(BuildContext context) {
    final AkibaColors c = AkibaColors.of(context);

    return Container(
      width: double.infinity,
      color: c.ochre.withValues(alpha: 0.16),
      padding: const EdgeInsets.symmetric(
        horizontal: AkibaSpacing.screen,
        vertical: AkibaSpacing.sm,
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.science_outlined, size: 16, color: c.ochre),
          const SizedBox(width: AkibaSpacing.sm),
          Expanded(
            child: Text(
              AkibaL10n.tr('sim_banner'),
              style: AkibaTypography.label.copyWith(
                color: c.textPrimary,
                fontSize: 11,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
