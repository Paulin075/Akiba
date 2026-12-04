import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/theme/akiba_colors.dart';
import '../../core/theme/akiba_tokens.dart';
import '../../core/theme/akiba_typography.dart';
import '../../core/widgets/brand_logo.dart';
import '../../data/akiba_store.dart';
import '../../data/models/account.dart';

/// Personnalisation des comptes sans toucher à leurs identifiants ni mouvements.
class AccountsServicesPage extends StatefulWidget {
  const AccountsServicesPage({
    super.key,
    required this.store,
    required this.onChanged,
  });

  final AkibaStore store;
  final VoidCallback onChanged;

  @override
  State<AccountsServicesPage> createState() => _AccountsServicesPageState();
}

class _AccountsServicesPageState extends State<AccountsServicesPage> {
  List<Account> _accounts = const <Account>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final List<Account> accounts = await widget.store.accounts();
    if (!mounted) return;
    setState(() {
      _accounts = accounts;
      _loading = false;
    });
  }

  Future<void> _edit({Account? account}) async {
    final _AccountDraft? draft = await showDialog<_AccountDraft>(
      context: context,
      builder: (BuildContext context) => _AccountEditorDialog(account: account),
    );
    if (draft == null || !mounted) return;

    final DateTime now = DateTime.now();
    await widget.store.saveAccount(
      Account(
        id: account?.id ?? 'custom-${now.microsecondsSinceEpoch}',
        name: draft.name,
        // Un type personnalisé garde des opérations de compte génériques.
        // L'association SMS aux nouveaux opérateurs sera configurée plus tard.
        brand: account?.brand ?? AccountBrand.custom,
        archived: account?.archived ?? false,
        createdAt: account?.createdAt ?? now,
        customLogoData: draft.logoData,
      ),
    );
    widget.onChanged();
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final AkibaColors c = AkibaColors.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Comptes et services')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(AkibaSpacing.lg),
              children: <Widget>[
                Text(
                  'Personnalisez le nom et le logo de vos comptes. Les comptes '
                  'existants gardent leurs mouvements.',
                  style: AkibaTypography.body.copyWith(color: c.textMuted),
                ),
                const SizedBox(height: AkibaSpacing.lg),
                for (final Account account in _accounts) ...<Widget>[
                  Card(
                    color: c.surface,
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: AkibaSpacing.md,
                        vertical: AkibaSpacing.xs,
                      ),
                      leading: BrandLogo(
                        brand: account.brand,
                        size: BrandLogoSize.regular,
                        customLogoData: account.customLogoData,
                      ),
                      title: Text(account.name),
                      subtitle: Text(
                        account.brand == AccountBrand.custom
                            ? 'Type personnalisé · fonctions générales'
                            : account.brand.label,
                      ),
                      trailing: IconButton(
                        tooltip:
                            'Modifier le nom et le logo de ${account.name}',
                        onPressed: () => _edit(account: account),
                        icon: const Icon(Icons.edit_outlined),
                      ),
                      onTap: () => _edit(account: account),
                    ),
                  ),
                  const SizedBox(height: AkibaSpacing.xs),
                ],
                const SizedBox(height: AkibaSpacing.sm),
                FilledButton.icon(
                  onPressed: () => _edit(),
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Ajouter un type personnalisé'),
                ),
                const SizedBox(height: AkibaSpacing.md),
                Text(
                  'Les types personnalisés peuvent être renommés et recevoir '
                  'un logo. Leur détection SMS et leurs fonctions propres ne '
                  'sont pas encore activées.',
                  style: AkibaTypography.legend.copyWith(color: c.textMuted),
                ),
              ],
            ),
    );
  }
}

class _AccountDraft {
  const _AccountDraft({required this.name, required this.logoData});

  final String name;
  final String? logoData;
}

class _AccountEditorDialog extends StatefulWidget {
  const _AccountEditorDialog({this.account});

  final Account? account;

  @override
  State<_AccountEditorDialog> createState() => _AccountEditorDialogState();
}

class _AccountEditorDialogState extends State<_AccountEditorDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.account?.name ?? '',
  );
  String? _logoData;
  String? _error;

  @override
  void initState() {
    super.initState();
    _logoData = widget.account?.customLogoData;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pickLogo() async {
    final XFile? image = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 512,
      maxHeight: 512,
      imageQuality: 86,
    );
    if (image == null) return;
    final Uint8List bytes = await image.readAsBytes();
    if (!mounted) return;
    setState(() => _logoData = base64Encode(bytes));
  }

  @override
  Widget build(BuildContext context) {
    final AkibaColors c = AkibaColors.of(context);
    final AccountBrand brand = widget.account?.brand ?? AccountBrand.custom;
    return AlertDialog(
      backgroundColor: c.surface,
      title: Text(
        widget.account == null
            ? 'Créer un type personnalisé'
            : 'Modifier le compte',
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            TextField(
              controller: _name,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Nom'),
            ),
            const SizedBox(height: AkibaSpacing.lg),
            Center(
              child: BrandLogo(
                brand: brand,
                size: BrandLogoSize.large,
                customLogoData: _logoData,
              ),
            ),
            const SizedBox(height: AkibaSpacing.sm),
            OutlinedButton.icon(
              onPressed: _pickLogo,
              icon: const Icon(Icons.image_outlined),
              label: Text(
                _logoData == null ? 'Choisir un logo' : 'Changer le logo',
              ),
            ),
            if (_logoData != null)
              TextButton(
                onPressed: () => setState(() => _logoData = null),
                child: const Text('Utiliser le logo par défaut'),
              ),
            if (_error != null)
              Text(
                _error!,
                style: AkibaTypography.legend.copyWith(color: c.danger),
              ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: () {
            final String name = _name.text.trim();
            if (name.length < 2) {
              setState(
                () => _error = 'Le nom doit contenir au moins 2 caractères.',
              );
              return;
            }
            Navigator.of(
              context,
            ).pop(_AccountDraft(name: name, logoData: _logoData));
          },
          child: const Text('Enregistrer'),
        ),
      ],
    );
  }
}
