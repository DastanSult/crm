import 'package:flutter/material.dart';

import '../api.dart';
import '../session.dart';

class LoginScreen extends StatefulWidget {
  final Session session;
  const LoginScreen({super.key, required this.session});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  late final TextEditingController url;
  final login = TextEditingController();
  final password = TextEditingController();
  bool busy = false;
  bool showServer = false;
  String? error;

  @override
  void initState() {
    super.initState();
    url = TextEditingController(text: widget.session.serverUrl);
    // Если адрес ещё не настраивали, сразу показываем поле сервера.
    showServer = widget.session.serverUrl.isEmpty;
  }

  @override
  void dispose() {
    url.dispose();
    login.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (Api.normalize(url.text).isEmpty) {
      setState(() {
        showServer = true;
        error = 'Укажите адрес сервера — его показывает run.sh на компьютере';
      });
      return;
    }
    if (login.text.trim().isEmpty || password.text.isEmpty) {
      setState(() => error = 'Введите логин и пароль');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.session.login(url.text, login.text, password.text);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        busy = false;
        error = e.network ? 'Нет связи с сервером. Проверьте адрес и что телефон в той же Wi-Fi сети.' : e.message;
        if (e.network) showServer = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        busy = false;
        error = 'Сервер ответил не так, как ожидалось. Проверьте адрес: нужен адрес Мини CRM.';
        showServer = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('Мини CRM', style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text('Войдите в свой аккаунт', style: TextStyle(color: cs.onSurfaceVariant)),
                const SizedBox(height: 24),
                TextField(
                  controller: login,
                  autocorrect: false,
                  enableSuggestions: false,
                  textInputAction: TextInputAction.next,
                  autofillHints: const [AutofillHints.username],
                  decoration: const InputDecoration(labelText: 'Логин', border: OutlineInputBorder()),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: password,
                  obscureText: true,
                  autofillHints: const [AutofillHints.password],
                  onSubmitted: (_) => busy ? null : _submit(),
                  decoration: const InputDecoration(labelText: 'Пароль', border: OutlineInputBorder()),
                ),
                if (showServer) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: url,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    decoration: const InputDecoration(
                      labelText: 'Адрес сервера',
                      hintText: 'http://192.168.1.10:8000',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
                if (error != null)
                  Padding(padding: const EdgeInsets.only(top: 12), child: Text(error!, style: TextStyle(color: cs.error))),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: busy ? null : _submit,
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                  child: busy ? const SizedBox(height: 22, width: 22, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Войти'),
                ),
                if (!showServer)
                  TextButton(onPressed: () => setState(() => showServer = true), child: const Text('Изменить адрес сервера')),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
