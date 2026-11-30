import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../../core/format/akiba_money.dart';
import '../../core/sms/pending_sms_store.dart';
import '../../core/sms/sms_entry_intent.dart';
import '../../core/sms/sms_parser.dart';
import '../../core/state/akiba_data_revision.dart';
import '../../core/theme/akiba_colors.dart';
import '../../core/theme/akiba_tokens.dart';
import '../../core/theme/akiba_typography.dart';
import '../../core/widgets/akiba_surface_card.dart';
import '../../data/akiba_store.dart';
import '../../data/models/account.dart';
import '../../data/models/transaction_record.dart';

/// Page dédiée aux opérations détectées dans les SMS, sans saisie intermédiaire.
class SmsNotificationsPage extends StatefulWidget {
  const SmsNotificationsPage({
    super.key,
    required this.store,
    required this.revision,
    required this.masked,
    required this.onQueueChanged,
    required this.queueVersion,
  });

  final AkibaStore store;
  final AkibaDataRevision revision;
  final ValueListenable<bool> masked;
  final Future<List<PendingSms>> Function() onQueueChanged;
  final int queueVersion;

  @override
  State<SmsNotificationsPage> createState() => _SmsNotificationsPageState();
}

class _SmsNotificationsPageState extends State<SmsNotificationsPage> {
  List<PendingSms> _items = const <PendingSms>[];
  bool _loading = true;
  bool _working = false;

  /// Sens choisi à la main quand l'analyse n'a pas su le déduire du SMS.
  final Map<String, SmsDirection> _directions = <String, SmsDirection>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant SmsNotificationsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.queueVersion != widget.queueVersion) {
      _load();
    }
  }

  Future<void> _load() async {
    final List<PendingSms> items = await PendingSmsStore.load(widget.store);
    if (!mounted) return;
    setState(() {
      _items = items;
      _loading = false;
    });
    await widget.onQueueChanged();
  }

  Future<void> _remove(PendingSms item) async {
    await PendingSmsStore.remove(widget.store, item.id);
    await _load();
  }

  Future<void> _clearAll() async {
    if (_items.isEmpty || _working) return;
    setState(() => _working = true);
    await PendingSmsStore.clear(widget.store);
    await _load();
    if (mounted) setState(() => _working = false);
  }

  Future<void> _confirm(PendingSms item) async {
    if (_working) return;
    final SmsDraft? parsed = SmsParser.parseOne(
      item.body,
      now: item.receivedAt,
    );
    final SmsDirection direction =
        _directions[item.id] ?? parsed?.direction ?? SmsDirection.unknown;
    final SmsEntryIntent? intent = parsed == null
        ? null
        : SmsEntryIntent.fromDraft(parsed.copyWith(direction: direction));
    if (intent == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Ce SMS ne peut pas être validé.')),
      );
      return;
    }
    setState(() => _working = true);
    try {
      final List<Account> accounts = await widget.store.accounts();
      if (accounts.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Créez un compte avant de valider.')),
          );
        }
        return;
      }
      final Account account = _chooseAccount(accounts, intent.brandName);
      final DateTime now = DateTime.now();
      await widget.store.saveTransaction(
        TransactionRecord(
          id: 'sms-${now.microsecondsSinceEpoch}',
          accountId: account.id,
          amount: intent.income ? intent.amount : -intent.amount,
          kind: intent.income
              ? TransactionKind.income
              : TransactionKind.expense,
          occurredAt: intent.occurredAt ?? item.receivedAt,
          createdAt: now,
          note: intent.note,
          isNeutral: intent.isNeutral,
        ),
      );
      widget.revision.bump();
      await _remove(item);
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                '${intent.income ? 'Entrée' : 'Sortie'} enregistrée · ${account.name}',
              ),
            ),
          );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Enregistrement impossible. Réessayez.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Account _chooseAccount(List<Account> accounts, String? brandName) {
    if (brandName != null) {
      for (final Account account in accounts) {
        if (account.brand.name == brandName && !account.archived) {
          return account;
        }
      }
    }
    return accounts.firstWhere(
      (Account account) => !account.archived,
      orElse: () => accounts.first,
    );
  }

  @override
  Widget build(BuildContext context) {
    final AkibaColors c = AkibaColors.of(context);
    return ValueListenableBuilder<bool>(
      valueListenable: widget.masked,
      builder: (BuildContext context, bool masked, Widget? child) {
        return Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AkibaSpacing.screen,
                AkibaSpacing.lg,
                AkibaSpacing.screen,
                AkibaSpacing.md,
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'Notifications',
                          style: AkibaTypography.sectionTitle,
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${_items.length} opération${_items.length == 1 ? '' : 's'} à valider',
                          style: AkibaTypography.legend.copyWith(
                            color: c.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _items.isEmpty || _working ? null : _clearAll,
                    icon: const Icon(Icons.delete_outline_rounded),
                    label: const Text('Tout effacer'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _items.isEmpty
                  ? Center(
                      child: Text(
                        'Aucune opération à valider.',
                        style: AkibaTypography.body.copyWith(
                          color: c.textMuted,
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(
                        AkibaSpacing.screen,
                        0,
                        AkibaSpacing.screen,
                        AkibaSpacing.xxl,
                      ),
                      itemCount: _items.length,
                      separatorBuilder: (BuildContext context, int index) =>
                          const SizedBox(height: AkibaSpacing.sm),
                      itemBuilder: (BuildContext context, int index) =>
                          _notificationCard(context, _items[index], masked),
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _notificationCard(BuildContext context, PendingSms item, bool masked) {
    final AkibaColors c = AkibaColors.of(context);
    final SmsDraft? draft = SmsParser.parseOne(
      item.body,
      now: item.receivedAt,
    );
    final SmsSuggestionData data = SmsSuggestionData.fromDraft(draft);
    final SmsDirection direction =
        _directions[item.id] ?? draft?.direction ?? SmsDirection.unknown;
    final bool undecided = direction == SmsDirection.unknown;
    final bool income = direction == SmsDirection.income;
    return AkibaSurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                undecided
                    ? Icons.help_outline_rounded
                    : income
                    ? Icons.south_west_rounded
                    : Icons.north_east_rounded,
                color: undecided
                    ? c.ochre
                    : income
                    ? c.success
                    : c.danger,
                size: 19,
              ),
              const SizedBox(width: AkibaSpacing.sm),
              Expanded(
                child: Text(
                  undecided
                      ? 'Sens à vérifier'
                      : income
                      ? 'Dépôt / réception'
                      : 'Retrait / paiement',
                  style: AkibaTypography.label.copyWith(color: c.textPrimary),
                ),
              ),
              IconButton(
                tooltip: 'Ignorer',
                onPressed: _working ? null : () => _remove(item),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          Text(
            AkibaMoney.format(data.amount, masked: masked),
            style: AkibaTypography.money(23, color: c.terracotta),
          ),
          if (data.label.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: AkibaSpacing.xs),
              child: Text(
                data.label,
                style: AkibaTypography.legend.copyWith(color: c.textMuted),
              ),
            ),
          const SizedBox(height: AkibaSpacing.md),
          Container(
            padding: const EdgeInsets.all(AkibaSpacing.md),
            decoration: BoxDecoration(
              color: c.surfaceElevated.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(AkibaRadii.card),
            ),
            child: Column(
              children: <Widget>[
                _detailRow(
                  context,
                  Icons.account_balance_wallet_outlined,
                  'Compte concerné',
                  draft?.operator ?? 'Compte principal',
                ),
                const SizedBox(height: AkibaSpacing.sm),
                _detailRow(
                  context,
                  Icons.schedule_rounded,
                  'Date',
                  _formatDate(draft?.occurredAt ?? item.receivedAt),
                ),
                const SizedBox(height: AkibaSpacing.sm),
                _detailRow(
                  context,
                  Icons.person_outline_rounded,
                  'Correspondant',
                  draft?.counterpart ?? 'Non précisé',
                ),
                const SizedBox(height: AkibaSpacing.sm),
                _detailRow(
                  context,
                  Icons.tag_rounded,
                  'Référence',
                  draft?.reference ?? 'Non disponible',
                ),
                if (draft?.fee case final int fee) ...<Widget>[
                  const SizedBox(height: AkibaSpacing.sm),
                  _detailRow(
                    context,
                    Icons.payments_outlined,
                    'Frais',
                    AkibaMoney.format(fee, masked: masked),
                  ),
                ],
              ],
            ),
          ),
          if (undecided && (draft?.amount ?? 0) > 0) ...<Widget>[
            const SizedBox(height: AkibaSpacing.sm),
            Row(
              children: <Widget>[
                ChoiceChip(
                  label: const Text('Entrée'),
                  selected: false,
                  onSelected: _working
                      ? null
                      : (_) => setState(
                          () => _directions[item.id] = SmsDirection.income,
                        ),
                ),
                const SizedBox(width: AkibaSpacing.sm),
                ChoiceChip(
                  label: const Text('Sortie'),
                  selected: false,
                  onSelected: _working
                      ? null
                      : (_) => setState(
                          () => _directions[item.id] = SmsDirection.expense,
                        ),
                ),
              ],
            ),
          ],
          const SizedBox(height: AkibaSpacing.sm),
          FilledButton.icon(
            onPressed: _working || (draft?.amount ?? 0) <= 0 || undecided
                ? null
                : () => _confirm(item),
            icon: const Icon(Icons.check_rounded),
            label: const Text('Confirmer'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(AkibaSizes.touchTarget),
            ),
          ),
        ],
      ),
    );
  }

  Widget _detailRow(
    BuildContext context,
    IconData icon,
    String label,
    String value,
  ) {
    final AkibaColors c = AkibaColors.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Icon(icon, size: 16, color: c.textMuted),
        const SizedBox(width: AkibaSpacing.sm),
        SizedBox(
          width: 112,
          child: Text(
            label,
            style: AkibaTypography.legend.copyWith(color: c.textMuted),
          ),
        ),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: AkibaTypography.legend.copyWith(color: c.textPrimary),
          ),
        ),
      ],
    );
  }

  String _formatDate(DateTime date) {
    final String day = date.day.toString().padLeft(2, '0');
    final String month = date.month.toString().padLeft(2, '0');
    final String hour = date.hour.toString().padLeft(2, '0');
    final String minute = date.minute.toString().padLeft(2, '0');
    return '$day/$month/${date.year} · $hour:$minute';
  }
}

class SmsSuggestionData {
  const SmsSuggestionData(this.amount, this.label);

  final int amount;
  final String label;

  factory SmsSuggestionData.fromDraft(SmsDraft? draft) {
    if (draft == null) {
      return const SmsSuggestionData(0, 'Message non interprété');
    }
    return SmsSuggestionData(
      draft.amount,
      <String>[
        if (draft.operator != null) draft.operator!,
        if (draft.counterpart != null) draft.counterpart!,
        if (draft.reference != null) 'Réf ${draft.reference}',
      ].join(' · '),
    );
  }
}
