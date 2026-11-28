import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';

import '../../core/format/akiba_money.dart';
import '../../core/sms/pending_sms_store.dart';
import '../../core/state/akiba_data_revision.dart';
import '../../data/akiba_store.dart';
import '../quick_entry/quick_entry.dart';
import '../../core/sms/sms_entry_intent.dart';
import '../../core/sms/sms_parser.dart';
import '../../core/theme/akiba_colors.dart';
import '../../core/theme/akiba_tokens.dart';
import '../../core/theme/akiba_typography.dart';
import '../../core/widgets/akiba_surface_card.dart';

/// Décision prise dans la modale de validation d'un SMS détecté.
class SmsValidationDecision {
  const SmsValidationDecision.keep(this.intent) : ignored = false;

  const SmsValidationDecision.ignore() : intent = null, ignored = true;

  /// Préremplissage à envoyer à la saisie rapide (`null` si ignoré).
  final SmsEntryIntent? intent;

  final bool ignored;
}

/// Suggestion lisible tirée d'un SMS, sans jamais afficher le texte brut.
class SmsSuggestion {
  const SmsSuggestion({
    required this.label,
    required this.amount,
    required this.income,
    this.occurredAt,
  });

  final String label;
  final int amount;
  final bool income;
  final DateTime? occurredAt;

  static SmsSuggestion? fromDraft(SmsDraft? draft) {
    if (draft == null || !draft.isUsable) return null;
    return SmsSuggestion(
      label: <String>[
        if (draft.operator != null) draft.operator!,
        if (draft.counterpart != null) draft.counterpart!,
        if (draft.reference != null) 'Réf ${draft.reference}',
      ].join(' · '),
      amount: draft.amount,
      income: draft.direction == SmsDirection.income,
      occurredAt: draft.occurredAt,
    );
  }
}

/// SMS de démonstration utilisés en mode debug par « Ajouter un SMS de test
/// » : ils traversent exactement le même chemin qu'un vrai SMS (analyse,
/// file chiffrée, pastille, modale de validation), sans attendre un dépôt réel.
const List<String> smsTestSamples = <String>[
  'Flooz : Vous avez recu 25000 FCFA de la part de KOFFI AMEGAN. '
      'Reference FL1234567. Votre nouveau solde est de 45300 FCFA.',
  'MIXX BY YAS: Retrait de 5000 FCFA effectue. Frais 100 FCFA. '
      'Reference MX998877. Nouveau solde 12300 FCFA.',
  'ORABANK : Debit de 15000 FCFA sur votre compte le 27/11. '
      'Libelle : ACHAT. Reference ORB4455.',
];

/// Traite toute la file des extraits non confirmés : **une modale par SMS**,
/// champs préremplis, écriture uniquement après « Valider ».
///
/// Renvoie le nombre d'extraits encore en attente (pastille de l'accueil).
Future<int> runPendingSmsValidation(
  BuildContext context, {
  required AkibaStore store,
  required AkibaDataRevision revision,
  bool masked = false,
}) async {
  while (true) {
    final List<PendingSms> queue = await PendingSmsStore.load(store);
    if (queue.isEmpty) return 0;
    if (!context.mounted) return queue.length;

    final PendingSms pending = queue.first;
    final SmsValidationDecision? decision = await showSmsValidationSheet(
      context,
      pending: pending,
      masked: masked,
    );
    if (decision == null) return queue.length;
    if (!context.mounted) return queue.length;

    final SmsEntryIntent? intent = decision.intent;
    if (intent != null) {
      await openQuickEntry(
        context,
        store: store,
        revision: revision,
        mode: intent.isNeutral
            ? QuickEntryMode.thirdParty
            : (intent.income ? QuickEntryMode.income : QuickEntryMode.expense),
        prefill: intent,
      );
    }
    // Ignoré, validé, ou saisie abandonnée : la personne a tranché, l'extrait
    // quitte la file pour ne pas revenir en boucle à chaque ouverture.
    await PendingSmsStore.remove(store, pending.id);
  }
}

/// Modale de validation d'un extrait SMS : champs déjà remplis, un seul geste
/// pour enregistrer, un seul geste pour ignorer.
Future<SmsValidationDecision?> showSmsValidationSheet(
  BuildContext context, {
  required PendingSms pending,
  bool masked = false,
}) {
  final SmsDraft? draft = SmsParser.parseOne(pending.body);
  final SmsEntryIntent? intent = draft == null
      ? null
      : SmsEntryIntent.fromDraft(draft);
  final SmsSuggestion? suggestion = SmsSuggestion.fromDraft(draft);

  return showModalBottomSheet<SmsValidationDecision>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AkibaColors.of(context).surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(AkibaRadii.card),
      ),
    ),
    builder: (BuildContext context) {
      final AkibaColors c = AkibaColors.of(context);
      return SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            AkibaSpacing.screen,
            AkibaSpacing.lg,
            AkibaSpacing.screen,
            AkibaSpacing.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Center(
                child: Container(
                  width: 44,
                  height: 4,
                  decoration: BoxDecoration(
                    color: c.surfaceElevated,
                    borderRadius: BorderRadius.circular(AkibaRadii.pill),
                  ),
                ),
              ),
              const SizedBox(height: AkibaSpacing.lg),
              Text(
                'SMS financier détecté',
                style: AkibaTypography.sectionTitle.copyWith(
                  color: c.textPrimary,
                ),
              ),
              const SizedBox(height: AkibaSpacing.xs),
              Text(
                'Vérifiez la proposition puis validez : rien n’est enregistré '
                'avant votre confirmation.',
                style: AkibaTypography.legend.copyWith(color: c.textMuted),
              ),
              const SizedBox(height: AkibaSpacing.lg),
              if (suggestion == null)
                AkibaSurfaceCard(
                  child: Text(
                    'Ce message n’a pas pu être interprété. Vous pouvez '
                    'l’ignorer et saisir l’opération à la main.',
                    style: AkibaTypography.body.copyWith(color: c.textMuted),
                  ),
                )
              else
                AkibaSurfaceCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Icon(
                            suggestion.income
                                ? Icons.south_west_rounded
                                : Icons.north_east_rounded,
                            size: 18,
                            color: suggestion.income ? c.success : c.danger,
                          ),
                          const SizedBox(width: AkibaSpacing.sm),
                          Expanded(
                            child: Text(
                              suggestion.income
                                  ? 'Dépôt / réception'
                                  : 'Retrait / paiement',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: c.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: AkibaSpacing.sm),
                      Text(
                        AkibaMoney.format(suggestion.amount, masked: masked),
                        style: AkibaTypography.money(24, color: c.terracotta),
                      ),
                      if (suggestion.occurredAt != null) ...<Widget>[
                        const SizedBox(height: AkibaSpacing.xs),
                        Text(
                          'Date lue : '
                          '${suggestion.occurredAt!.day.toString().padLeft(2, '0')}/'
                          '${suggestion.occurredAt!.month.toString().padLeft(2, '0')}/'
                          '${suggestion.occurredAt!.year}',
                          style: AkibaTypography.legend.copyWith(
                            color: c.textMuted,
                          ),
                        ),
                      ],
                      if (suggestion.label.isNotEmpty) ...<Widget>[
                        const SizedBox(height: AkibaSpacing.xs),
                        Text(
                          suggestion.label,
                          style: AkibaTypography.legend.copyWith(
                            color: c.textMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              const SizedBox(height: AkibaSpacing.lg),
              if (intent != null)
                FilledButton(
                  onPressed: () => Navigator.of(
                    context,
                  ).pop(SmsValidationDecision.keep(intent)),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(AkibaSizes.touchTarget),
                    backgroundColor: c.terracotta,
                    foregroundColor: c.onTerracotta,
                  ),
                  child: const Text('Valider et enregistrer'),
                ),
              const SizedBox(height: AkibaSpacing.sm),
              OutlinedButton(
                onPressed: () => Navigator.of(
                  context,
                ).pop(const SmsValidationDecision.ignore()),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(AkibaSizes.touchTarget),
                ),
                child: const Text('Ignorer cet extrait'),
              ),
              if (kDebugMode)
                Padding(
                  padding: const EdgeInsets.only(top: AkibaSpacing.sm),
                  child: Text(
                    'Mode debug : le texte du SMS reste chiffré dans la base.',
                    textAlign: TextAlign.center,
                    style: AkibaTypography.legend.copyWith(
                      color: c.textMuted,
                      fontSize: 11,
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}
