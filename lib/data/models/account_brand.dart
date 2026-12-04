/// Supports financiers gérés par AKIBA et leur logo officiel.
///
/// Le libellé et l'asset vivent dans la couche données ; la présentation
/// (icône de repli) est ajoutée par `core/widgets/brand_logo.dart`.
enum AccountBrand {
  liquide('Liquide', null),
  flooz('Flooz', 'assets/logos/flooz.jpg'),
  mixxByYas('Mixx by Yas', 'assets/logos/mixx.png'),
  orabank('Orabank', 'assets/logos/orabank.png'),
  custom('Personnalisé', null);

  const AccountBrand(this.label, this.asset);

  /// Nom affiché du support.
  final String label;

  /// Logo officiel (`null` : emblème dessiné, cas du liquide).
  final String? asset;

  /// Marques fournies par AKIBA ; les types personnalisés sont créés depuis
  /// la page Comptes et services et ne sont pas proposés à l'onboarding.
  static const List<AccountBrand> predefined = <AccountBrand>[
    AccountBrand.liquide,
    AccountBrand.flooz,
    AccountBrand.mixxByYas,
    AccountBrand.orabank,
  ];

  /// Version **carrée** du logo, pour les tuiles d'icône (accueil).
  ///
  /// Orabank n'a qu'un logotype très large (255 × 79) : réduit à 44 dp il
  /// devenait illisible, d'où ce carré taillé dans sa marque verte.
  String? get iconAsset => switch (this) {
    AccountBrand.orabank => 'assets/logos/orabank_square.png',
    _ => asset,
  };

  /// Relit un support depuis la base (repli liquide si valeur inconnue).
  static AccountBrand fromStorage(String value) {
    for (final AccountBrand brand in values) {
      if (brand.name == value) return brand;
    }
    return liquide;
  }
}
