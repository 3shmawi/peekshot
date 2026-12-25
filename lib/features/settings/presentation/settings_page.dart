import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:peekshot/core/legal/legal_links.dart';
import 'package:peekshot/features/settings/presentation/settings_cubit.dart';
import 'package:peekshot/features/settings/presentation/settings_view.dart';

class SettingsPage extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final cubit = context.watch<SettingsCubit>();
    return SettingsView(
      settings: cubit.state,
      onLocaleChanged: cubit.setLocale,
      onThemeModeChanged: cubit.setThemeMode,
      onOpenPrivacy: _open(LegalLinks.privacy),
      onOpenTerms: _open(LegalLinks.terms),
      onOpenLicenses: () => showLicensePage(context: context),
    );
  }
}

/// Opens [url] in the browser; null (row hidden) while there's no website.
VoidCallback? _open(Uri? url) =>
    url == null ? null : () => unawaited(openLegalPage(url));
