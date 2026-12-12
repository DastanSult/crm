import 'package:flutter/material.dart';

import '../api.dart';
import '../session.dart';
import '../store.dart';
import '../util.dart';

class SettingsScreen extends StatefulWidget {
  final CrmStore store;
  final Session session;
  const SettingsScreen({super.key, required this.store, required this.session});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController url;
  String? status;
  bool ok = false;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    url = TextEditingController(text: widget.store.serverUrl);
  }

  @override
  void dispose() {
    url.dispose();
    super.dispose();
  }

  Future<void> _test() async {
    setState(() {
      busy = true;
      status = null;
    });
    try {
      await Api(url.text).health();
      ok = true;
      status = 'Сервер отвечает';
    } on ApiException catch (e) {
      ok = false;
      status = e.message;
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _save() async {
    setState(() => busy = true);
    await widget.store.setServer(url.text);
    if (!mounted) return;
    setState(() => busy = false);
    snack(context, widget.store.error == null ? 'Подключено' : 'Адрес сохранён, но сервер не отвечает');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Настройки')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const CircleAvatar(child: Icon(Icons.person_outline)),
            title: Text(widget.session.user?.name ?? ''),
            subtitle: Text('${widget.session.user?.login ?? ''} · администратор'),
            trailing: OutlinedButton(
              onPressed: () async {
                if (!await confirmDialog(context, 'Выйти из аккаунта?', action: 'Выйти')) return;
                final nav = Navigator.of(context);
                await widget.session.logout();
                nav.popUntil((r) => r.isFirst);
              },
              child: const Text('Выйти'),
            ),
          ),
          const Divider(height: 32),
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
          const SizedBox(height: 8),
          Text(
            'Телефон и компьютер должны быть в одной Wi-Fi сети. Адрес компьютера в сети покажет скрипт запуска сервера. '
            'Для Android-эмулятора используйте http://10.0.2.2:8000.',
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
          ),
          const SizedBox(height: 16),
          Row(children: [
            OutlinedButton(onPressed: busy ? null : _test, child: const Text('Проверить')),
            const SizedBox(width: 8),
            FilledButton(onPressed: busy ? null : _save, child: const Text('Сохранить')),
          ]),
          if (status != null) Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(status!, style: TextStyle(color: ok ? const Color(0xFF167A3B) : cs.error)),
          ),
          const Divider(height: 40),
          const Text('Данные', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () => widget.store.run(widget.store.api.seedDemo, onError: (m) => snack(context, m)).then((r) {
              if (r && mounted) snack(context, 'Примеры добавлены');
            }),
            child: const Text('Загрузить примеры'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            style: OutlinedButton.styleFrom(foregroundColor: cs.error),
            onPressed: () async {
              if (!await confirmDialog(context, 'Удалить примеры вместе с их заказами?')) return;
              final r = await widget.store.run(widget.store.api.clearDemo, onError: (m) => snack(context, m));
              if (r && mounted) snack(context, 'Примеры удалены');
            },
            child: const Text('Удалить примеры'),
          ),
          const SizedBox(height: 8),
          Text('Резервная копия и импорт — в веб-версии (кнопка «Данные»).', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
        ],
      ),
    );
  }
}
