import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Дневная или ночная тема. Пока кнопку не трогали, приложение повторяет настройку телефона.
class ThemeSetting extends ValueNotifier<ThemeMode> {
  ThemeSetting(this.prefs)
      : super(switch (prefs.getString('theme')) {
          'light' => ThemeMode.light,
          'dark' => ThemeMode.dark,
          _ => ThemeMode.system,
        });

  final SharedPreferences prefs;

  /// [shown] — что на экране сейчас, [device] — что выбрано в настройках телефона.
  void toggle({required Brightness shown, required Brightness device}) {
    final next = shown == Brightness.dark ? Brightness.light : Brightness.dark;
    if (next == device) {
      value = ThemeMode.system; // совпало с телефоном: снова следуем за ним
      prefs.remove('theme');
    } else {
      value = next == Brightness.dark ? ThemeMode.dark : ThemeMode.light;
      prefs.setString('theme', value.name);
    }
  }
}

class ThemeButton extends StatelessWidget {
  final ThemeSetting theme;
  const ThemeButton(this.theme, {super.key});

  @override
  Widget build(BuildContext context) {
    final shown = Theme.of(context).brightness;
    final dark = shown == Brightness.dark;
    return IconButton(
      tooltip: dark ? 'Включить дневную тему' : 'Включить ночную тему',
      icon: Icon(dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
      onPressed: () => theme.toggle(shown: shown, device: MediaQuery.platformBrightnessOf(context)),
    );
  }
}
