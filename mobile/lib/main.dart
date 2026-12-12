import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'screens/home_screen.dart';
import 'screens/login_screen.dart';
import 'screens/work_screen.dart';
import 'session.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  runApp(CrmApp(session: Session(prefs)));
}

class CrmApp extends StatelessWidget {
  final Session session;
  const CrmApp({super.key, required this.session});

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF2557D6);
    return ValueListenableBuilder(
      valueListenable: session.theme,
      builder: (context, mode, _) => MaterialApp(
        title: 'Мини CRM',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(colorSchemeSeed: seed),
        darkTheme: ThemeData(colorSchemeSeed: seed, brightness: Brightness.dark),
        themeMode: mode,
        // Что показывать, решает роль: не вошли — вход, админ — полный CRM, сотрудник — только его заказы.
        home: ListenableBuilder(
          listenable: session,
          builder: (context, _) {
            final u = session.user;
            if (!session.loggedIn || u == null) return LoginScreen(key: const ValueKey('login'), session: session);
            if (u.isAdmin) {
              return HomeScreen(key: ValueKey('admin-${u.id}'), store: session.adminStore, session: session);
            }
            return WorkScreen(key: ValueKey('work-${u.id}'), session: session);
          },
        ),
      ),
    );
  }
}
