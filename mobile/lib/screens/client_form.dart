import 'package:flutter/material.dart';

import '../models.dart';
import '../store.dart';
import '../util.dart';

class ClientForm extends StatefulWidget {
  final CrmStore store;
  final Client? client;
  const ClientForm({super.key, required this.store, this.client});

  @override
  State<ClientForm> createState() => _ClientFormState();
}

class _ClientFormState extends State<ClientForm> {
  final _key = GlobalKey<FormState>();
  late final TextEditingController name, phone, email, company, source, note;
  bool busy = false;
  late String kind;

  @override
  void initState() {
    super.initState();
    final c = widget.client;
    kind = c?.kind ?? 'once';
    name = TextEditingController(text: c?.name ?? '');
    phone = TextEditingController(text: c?.phone ?? '');
    email = TextEditingController(text: c?.email ?? '');
    company = TextEditingController(text: c?.company ?? '');
    source = TextEditingController(text: c?.source ?? '');
    note = TextEditingController(text: c?.note ?? '');
  }

  @override
  void dispose() {
    for (final c in [name, phone, email, company, source, note]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_key.currentState!.validate()) return;
    setState(() => busy = true);
    final data = {
      'name': name.text.trim(),
      'phone': phone.text.trim(),
      'email': email.text.trim(),
      'company': company.text.trim(),
      'source': source.text.trim(),
      'kind': kind,
      'note': note.text.trim(),
      'demo': false,
    };
    final c = widget.client;
    final ok = await widget.store.run(
      () => c == null ? widget.store.api.createClient(data) : widget.store.api.updateClient(c.id, data),
      onError: (m) => snack(context, m),
    );
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      setState(() => busy = false);
    }
  }

  Future<void> _delete() async {
    final c = widget.client!;
    if (!await confirmDialog(context, 'Удалить клиента «${c.name}» вместе со всеми заказами и историей?')) return;
    final ok = await widget.store.run(() => widget.store.api.deleteClient(c.id), onError: (m) => snack(context, m));
    if (ok && mounted) Navigator.popUntil(context, (r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.client != null;
    return Scaffold(
      appBar: AppBar(
        title: Text(editing ? 'Клиент' : 'Новый клиент'),
        actions: [
          if (editing) IconButton(tooltip: 'Удалить', icon: const Icon(Icons.delete_outline), onPressed: _delete),
        ],
      ),
      body: Form(
        key: _key,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text('Тип клиента'),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              segments: [
                for (final e in clientKinds.entries) ButtonSegment(value: e.key, label: Text(e.value)),
              ],
              selected: {kind},
              onSelectionChanged: (v) => setState(() => kind = v.first),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: name,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Имя *', border: OutlineInputBorder()),
              validator: (v) => (v ?? '').trim().isEmpty ? 'Укажите имя клиента' : null,
              maxLength: 120,
            ),
            const SizedBox(height: 4),
            TextFormField(
              controller: phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Телефон', hintText: '+996 ', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: email,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: 'Email', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: company,
              decoration: const InputDecoration(labelText: 'Компания', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: source,
              decoration: const InputDecoration(labelText: 'Источник', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 8),
            Wrap(spacing: 6, children: [
              for (final s in sourceSuggestions) ActionChip(label: Text(s), onPressed: () => setState(() => source.text = s)),
            ]),
            const SizedBox(height: 16),
            TextFormField(
              controller: note,
              minLines: 3,
              maxLines: 6,
              decoration: const InputDecoration(labelText: 'Заметка', border: OutlineInputBorder(), alignLabelWithHint: true),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: busy ? null : _save,
              child: Text(editing ? 'Сохранить' : 'Добавить клиента'),
            ),
          ],
        ),
      ),
    );
  }
}
