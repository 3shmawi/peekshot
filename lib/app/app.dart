import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:peekshot/app/app_shell.dart';
import 'package:peekshot/core/di/dependencies.dart';
import 'package:peekshot/features/settings/domain/entities/app_settings.dart';
import 'package:peekshot/features/settings/presentation/settings_cubit.dart';

/// Root widget: provides app-wide blocs, then builds the shell.
class App extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => SettingsCubit(Dependencies.settingsRepository),
      child: BlocBuilder<SettingsCubit, AppSettings>(
        builder: (context, settings) => AppShell(settings: settings),
      ),
    );
  }
}
