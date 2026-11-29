import 'package:flutter/material.dart';

import '../theme/akiba_colors.dart';
import '../theme/akiba_tokens.dart';

/// Tuile d'action rapide : surface blanche arrondie, icône 24 dp, libellé 12 pt.
class QuickActionTile extends StatelessWidget {
  const QuickActionTile({
    super.key,
    required this.icon,
    required this.label,
    this.onTap,
    this.caption,
    this.leading,
  });

  final IconData icon;

  /// Remplaçant optionnel de l'icône (logo officiel d'un compte, par exemple).
  final Widget? leading;
  final String label;
  final VoidCallback? onTap;

  /// Précision optionnelle sous le libellé (montant d'un compte, par exemple).
  final String? caption;

  @override
  Widget build(BuildContext context) {
    final AkibaColors c = AkibaColors.of(context);

    return Semantics(
      button: true,
      label: label,
      child: Material(
        color: c.surface,
        borderRadius: BorderRadius.circular(AkibaRadii.card),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AkibaSpacing.sm,
              vertical: AkibaSpacing.md,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Container(
                  width: AkibaSizes.touchTarget,
                  height: AkibaSizes.touchTarget,
                  decoration: BoxDecoration(
                    color: c.iconTile,
                    borderRadius: BorderRadius.circular(AkibaRadii.iconTile),
                  ),
                  child: leading == null
                      ? Icon(icon, size: 24, color: c.terracotta)
                      : Padding(
                          padding: const EdgeInsets.all(3),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(
                              AkibaRadii.iconTile - 4,
                            ),
                            child: leading,
                          ),
                        ),
                ),
                const SizedBox(height: AkibaSpacing.sm),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: c.textPrimary,
                  ),
                ),
                if (caption != null) ...<Widget>[
                  const SizedBox(height: 2),
                  // Montant d'un compte : il réduit son corps plutôt que d'être
                  // tronqué (« 40 000 FC… »), comme sur les cartes de solde.
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      caption!,
                      maxLines: 1,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w500,
                        color: c.textMuted,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
