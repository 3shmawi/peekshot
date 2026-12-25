import 'dart:async';

import 'package:flutter/material.dart';
import 'package:peekshot/core/adaptive/adaptive.dart';
import 'package:peekshot/core/privacy/consent.dart';
import 'package:peekshot/core/privacy/consent_sheet.dart';
import 'package:peekshot/features/settings/presentation/widgets/settings_tiles.dart';
import 'package:peekshot/l10n/l10n.dart';

/// Settings groups that wire themselves to a service: the project's modules
/// (sign-in, paid features, notifications) and Privacy. The settings page
/// stays the same whatever modules the app has.
class SettingsModuleSections extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Only when an analytics SDK is set up in the env file.
        if (ConsentListener.isNeeded) ...[
          SettingsSectionHeader(l10n.settingsPrivacySection),
          SettingsGroup(
            children: [
              ValueListenableBuilder<ConsentChoice>(
                valueListenable: Consent.analytics,
                builder: (context, choice, _) => SettingsSwitchRow(
                  key: const Key('settings_usage_data'),
                  label: l10n.settingsUsageData,
                  subtitle: l10n.settingsUsageDataHelp,
                  icon: AdaptiveIcons.privacy(context),
                  value: choice == ConsentChoice.granted,
                  onChanged: (on) => unawaited(
                    Consent.set(
                      on ? ConsentChoice.granted : ConsentChoice.denied,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
