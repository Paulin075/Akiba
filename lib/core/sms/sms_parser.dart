/// Lecture locale des SMS financiers (Flooz, Mixx by Yas, Orabank).
///
/// Aucun réseau : le texte fourni par la personne est analysé, puis chaque
/// proposition est relue et validée à la main. Rien n'est enregistré sans
/// confirmation.
library;

enum SmsDirection { income, expense, unknown }

class SmsDraft {
  const SmsDraft({
    required this.raw,
    required this.amount,
    required this.direction,
    this.operator,
    this.reference,
    this.counterpart,
    this.fee,
    this.occurredAt,
    this.isNeutral = false,
  });

  final String raw;
  final int amount;
  final SmsDirection direction;
  final String? operator;
  final String? reference;
  final String? counterpart;
  final int? fee;
  final DateTime? occurredAt;
  final bool isNeutral;

  bool get isUsable => amount > 0 && direction != SmsDirection.unknown;

  SmsDraft copyWith({bool? isNeutral, int? amount, SmsDirection? direction}) {
    return SmsDraft(
      raw: raw,
      amount: amount ?? this.amount,
      direction: direction ?? this.direction,
      operator: operator,
      reference: reference,
      counterpart: counterpart,
      fee: fee,
      occurredAt: occurredAt,
      isNeutral: isNeutral ?? this.isNeutral,
    );
  }

  String get summary {
    final String sens = switch (direction) {
      SmsDirection.income => 'Entrée',
      SmsDirection.expense => 'Sortie',
      SmsDirection.unknown => 'À classer',
    };
    return '$sens · ${operator ?? 'opérateur inconnu'}';
  }
}

abstract final class SmsParser {
  static final RegExp _amount = RegExp(
    r'(\d{1,3}(?:[ .]\d{3})+|\d+)(?:[.,](\d{2}))?\s*(?:F\s?CFA|XOF|CFA)',
    caseSensitive: false,
  );

  static const List<String> _incomeWords = <String>[
    'recu',
    'transfert recu',
    'expediteur',
    'reception',
    'credit',
    'credite',
    'depose',
    'depot',
    'versement',
    'verse',
    'virement recu',
    'virement en votre faveur',
    'remboursement',
    'ajoute',
  ];

  static const List<String> _expenseWords = <String>[
    'envoye',
    'envoie',
    'envoyer',
    'envoyez',
    'envoi d argent',
    'envoi de fonds',
    'transfere',
    'transfert effectue',
    'transfert reussi',
    'transfert reussit',
    'transfert d argent effectue',
    'transfert d argent envoye',
    'transfert emis',
    'beneficiaire',
    'paiement',
    'paye',
    'achat',
    'retrait',
    'debit',
    'debite',
    'prelevement',
    'virement emis',
    'virement effectue',
    'cheque',
    'facture',
    'dab',
    'carte bancaire',
    'commission',
  ];

  /// Banques reconnues en plus d'Orabank : le libellé reste générique quand le
  /// nom exact n'est pas dans la liste.
  /// Mots qu’un « de X » de remplissage ne doit pas faire passer pour un nom
  /// de correspondant (« POINTS DE FIDELITE »).
  static const Set<String> _notNames = <String>{
    'fidelite',
    'fidélité',
    'argent',
    'transaction',
    'votre',
    'solde',
    'moov',
    'money',
    'flooz',
    'mixx',
    'yas',
  };

  static const List<String> _bankWords = <String>[
    'orabank',
    'bank',
    'banque',
    'boa',
    'ecobank',
    'coris',
    'nsia',
    'ubs',
    'bsic',
    'attijari',
    'société générale',
    'societe generale',
    'sgci',
  ];

  /// Découpe un texte en messages (un SMS par ligne vide ou « --- »).
  static List<String> splitMessages(String text) {
    return text
        .split(RegExp(r'\n\s*---+\s*\n|\n\s*\n'))
        .map((String part) => part.trim())
        .where((String part) => part.length > 8)
        .toList(growable: false);
  }

  /// Analyse un texte libre et renvoie une proposition par SMS reconnu.
  static List<SmsDraft> parse(String text, {DateTime? now}) {
    final DateTime reference = now ?? DateTime.now();
    final List<SmsDraft> drafts = <SmsDraft>[];
    for (final String message in splitMessages(text)) {
      final SmsDraft? draft = parseOne(message, now: reference);
      if (draft != null) drafts.add(draft);
    }
    if (drafts.isEmpty) {
      final SmsDraft? single = parseOne(text.trim(), now: reference);
      if (single != null) drafts.add(single);
    }
    return drafts;
  }

  static SmsDraft? parseOne(String message, {DateTime? now}) {
    if (message.trim().isEmpty) return null;
    final RegExpMatch? match = _amount.firstMatch(message);
    if (match == null) return null;

    final String digits = (match.group(1) ?? '').replaceAll(
      RegExp(r'[ .]'),
      '',
    );
    final int amount = int.tryParse(digits) ?? 0;
    if (amount <= 0) return null;

    final String lower = message.toLowerCase();
    final String operationText = _normalize(message);
    // Les SMS d'opérateurs contiennent presque toujours une accroche
    // publicitaire (« Cumulez des POINTS DE FIDELITE… ») avant la ligne de
    // l'opération. Le sens est donc déduit du mot le plus proche du montant,
    // pas du premier mot du message.
    //
    // Moov Money écrit « Transfert recu » + « Expéditeur: » pour une entrée et
    // « Transfert reussi » + « Beneficiaire: » pour un envoi : ces deux
    // libellés sont des indices directs, plus fiables que le vocabulaire.
    final bool hasBeneficiary = operationText.contains('beneficiaire');
    final bool hasSender = RegExp(
      r'\b(expediteur|emetteur)\b',
    ).hasMatch(operationText);

    SmsDirection direction;
    if (hasBeneficiary && !hasSender) {
      direction = SmsDirection.expense;
    } else if (hasSender && !hasBeneficiary) {
      direction = SmsDirection.income;
    } else {
      final int incomeDistance = _nearestDistance(
        operationText,
        _incomeWords,
        match.start,
      );
      final int expenseDistance = _nearestDistance(
        operationText,
        _expenseWords,
        match.start,
      );
      if (expenseDistance >= 0 &&
          (incomeDistance < 0 || expenseDistance <= incomeDistance)) {
        direction = SmsDirection.expense;
      } else if (incomeDistance >= 0) {
        direction = SmsDirection.income;
      } else {
        direction = SmsDirection.unknown;
      }
    }

    String? operator;
    if (lower.contains('flooz') || lower.contains('moov')) {
      operator = 'Flooz';
    } else if (lower.contains('mixx') || lower.contains('yas')) {
      operator = 'Mixx by Yas';
    } else if (lower.contains('orabank')) {
      operator = 'Orabank';
    } else if (_bankWords.any(lower.contains)) {
      // Banque non nommée précisément : on garde un libellé générique pour que
      // la fiche propose le compte bancaire sans inventer d'établissement.
      operator = 'Banque';
    }

    // `\b` est indispensable : sans lui, « POINTS DE FIDELITE » fournissait la
    // référence « ELITE » (le mot contient « id »), et la vraie référence du
    // SMS (« Txn ID: 041113198345 ») n’était jamais lue.
    final RegExpMatch? reference = RegExp(
      r'\b(?:r[ée]f[ée]rence|r[ée]f|reference|ref|transaction|txn|id)\b'
      r'[:\s#-]*([A-Z0-9]{4,})',
      caseSensitive: false,
    ).firstMatch(message);

    final RegExpMatch? fee = RegExp(
      r'frais[^0-9]{0,20}(\d[\d .]*)',
      caseSensitive: false,
    ).firstMatch(message);
    final int? feeAmount = fee == null
        ? null
        : int.tryParse(fee.group(1)!.replaceAll(RegExp(r'[ .]'), ''));

    // « Expéditeur: 22899703820 » (Moov Money) nomme le correspondant ; le
    // motif « de X » attrapait « POINTS DE FIDELITE » dans l’accroche
    // publicitaire. Un numéro n’est pas un nom : il n’est pas proposé comme
    // tiers, seule la référence reste dans le libellé.
    final RegExpMatch? sender = RegExp(
      r'(?:exp[ée]diteur|[ée]metteur)\s*:?\s*([^\n]{2,40})',
      caseSensitive: false,
    ).firstMatch(message);
    String? senderName = sender?.group(1)?.trim();
    if (senderName != null &&
        (senderName.isEmpty ||
            RegExp(r'^[+]?\d[\d .-]*$').hasMatch(senderName))) {
      senderName = null;
    }

    // « Beneficiaire: 22899703820 » nomme le destinataire d'un envoi ; comme
    // pour l'expéditeur, un numéro n'est pas un nom de tiers.
    final RegExpMatch? beneficiary = RegExp(
      r'b[ée]n[ée]ficiaire\s*:?\s*([^\n]{2,40})',
      caseSensitive: false,
    ).firstMatch(message);
    String? beneficiaryName = beneficiary?.group(1)?.trim();
    if (beneficiaryName != null &&
        (beneficiaryName.isEmpty ||
            RegExp(r'^[+]?\d[\d .-]*$').hasMatch(beneficiaryName))) {
      beneficiaryName = null;
    }

    // `\b` sur la préposition : sans lui, le « de » de « solde Moov Money »
    // faisait du nom de l'opérateur un correspondant.
    final RegExpMatch? from = RegExp(
      r"\b(?:de|par|chez)\s+([A-ZÉÈÀÂ][\wéèàâçôû'-]{2,}(?:\s+[A-ZÉÈÀÂ][\wéèàâçû'-]+)?)",
    ).firstMatch(message);
    final String? loose = from?.group(1);
    final String? counterpart =
        senderName ??
        beneficiaryName ??
        (loose != null && !_notNames.contains(loose.toLowerCase())
            ? loose
            : null);

    // Heure de l'opération quand l'opérateur l'écrit (« à 14h35 », « 14:35 »).
    // À défaut, l'heure du message ([now]) est reprise : l'ancien repli sur
    // midi affichait « 12:00 » sur toutes les fiches.
    final RegExpMatch? time = RegExp(
      r'\b([01]?\d|2[0-3])\s*[hH:]\s*([0-5]\d)\b',
    ).firstMatch(message);
    final int fallbackHour = now?.hour ?? 0;
    final int fallbackMinute = now?.minute ?? 0;

    final RegExpMatch? date = RegExp(
      r'(\d{2})[/-](\d{2})[/-](\d{4})',
    ).firstMatch(message);
    DateTime? occurredAt;
    if (date != null) {
      occurredAt = DateTime(
        int.parse(date.group(3)!),
        int.parse(date.group(2)!),
        int.parse(date.group(1)!),
        time == null ? fallbackHour : int.parse(time.group(1)!),
        time == null ? fallbackMinute : int.parse(time.group(2)!),
      );
    } else if (time != null && now != null) {
      occurredAt = DateTime(
        now.year,
        now.month,
        now.day,
        int.parse(time.group(1)!),
        int.parse(time.group(2)!),
      );
    }

    return SmsDraft(
      raw: message,
      amount: amount,
      direction: direction,
      operator: operator,
      reference: reference?.group(1),
      counterpart: counterpart,
      fee: feeAmount,
      occurredAt: occurredAt ?? now,
      isNeutral: lower.contains('pour le compte de') || lower.contains('tiers'),
    );
  }

  /// Distance entre le montant et la première occurrence la plus proche d'un
  /// des mots ; `-1` si aucun n'est présent.
  static int _nearestDistance(String text, List<String> words, int index) {
    int best = -1;
    for (final String word in words) {
      int from = 0;
      while (true) {
        final int found = text.indexOf(word, from);
        if (found < 0) break;
        final int distance = (found - index).abs();
        if (best < 0 || distance < best) best = distance;
        from = found + 1;
      }
    }
    return best;
  }

  static String _normalize(String text) => text
      .toLowerCase()
      .replaceAll(RegExp(r'[àáâä]'), 'a')
      .replaceAll(RegExp(r'[èéêë]'), 'e')
      .replaceAll(RegExp(r'[ìíîï]'), 'i')
      .replaceAll(RegExp(r'[òóôö]'), 'o')
      .replaceAll(RegExp(r'[ùúûü]'), 'u')
      .replaceAll('ç', 'c')
      .replaceAll(RegExp(r"['’]"), ' ')
      .replaceAll(RegExp(r'\s+'), ' ');
}
