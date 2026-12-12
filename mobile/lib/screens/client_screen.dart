import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models.dart';
import '../photos.dart';
import '../store.dart';
import '../util.dart';
import 'client_form.dart';
import 'deal_form.dart';

class ClientScreen extends StatefulWidget {
  final CrmStore store;
  final String clientId;
  const ClientScreen({super.key, required this.store, required this.clientId});

  @override
  State<ClientScreen> createState() => _ClientScreenState();
}

class _ClientScreenState extends State<ClientScreen> {
  final text = TextEditingController();
  String type = 'note';
  bool sending = false;

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  Future<void> _open(String url) async {
    try {
      final ok = await launchUrl(Uri.parse(url));
      if (!ok && mounted) snack(context, 'Не удалось открыть');
    } catch (_) {
      if (mounted) snack(context, 'Не удалось открыть');
    }
  }

  Future<void> _addAct() async {
    final t = text.text.trim();
    if (t.isEmpty || sending) return;
    setState(() => sending = true);
    final ok = await widget.store.run(
      () => widget.store.api.addAct({'clientId': widget.clientId, 'type': type, 'text': t}),
      onError: (m) => snack(context, m),
    );
    if (!mounted) return;
    setState(() => sending = false);
    if (ok) text.clear();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final c = store.clientById(widget.clientId);
        if (c == null) {
          return Scaffold(appBar: AppBar(), body: const Center(child: Text('Клиент не найден')));
        }
        final deals = store.dealsOf(c.id);
        final acts = store.actsOf(c.id);
        final cs = Theme.of(context).colorScheme;
        final tel = c.phone.replaceAll(RegExp(r'[^\d+]'), '');
        final line2 = ['${c.kindName} клиент', c.company, if (c.source.isNotEmpty) 'источник: ${c.source}'].where((e) => e.isNotEmpty).join(' · ');

        return Scaffold(
          appBar: AppBar(
            title: Text(c.name),
            actions: [
              IconButton(
                tooltip: 'Изменить',
                icon: const Icon(Icons.edit_outlined),
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ClientForm(store: store, client: c))),
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              if (line2.isNotEmpty) Text(line2, style: TextStyle(color: cs.onSurfaceVariant)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 4, children: [
                if (tel.length >= 5) ActionChip(avatar: const Icon(Icons.call, size: 18), label: Text(c.phone), onPressed: () => _open('tel:$tel')),
                if (c.email.contains('@')) ActionChip(avatar: const Icon(Icons.mail_outline, size: 18), label: Text(c.email), onPressed: () => _open('mailto:${c.email}')),
              ]),
              if (c.note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(c.note)),
              const SizedBox(height: 20),
              Row(children: [
                const Expanded(child: Text('Заказы', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
                OutlinedButton.icon(
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Заказ'),
                  onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => DealForm(store: store, presetClientId: c.id))),
                ),
              ]),
              const SizedBox(height: 8),
              if (deals.isEmpty) Text('Заказов пока нет.', style: TextStyle(color: cs.onSurfaceVariant)),
              for (final d in deals) _DealRow(store: store, deal: d),
              const SizedBox(height: 20),
              const Text('История', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Wrap(spacing: 6, children: [
                for (final e in actTypes.entries.where((e) => e.key != 'system'))
                  ChoiceChip(label: Text(e.value), selected: type == e.key, onSelected: (_) => setState(() => type = e.key)),
              ]),
              const SizedBox(height: 8),
              TextField(
                controller: text,
                minLines: 2,
                maxLines: 5,
                maxLength: 4000,
                decoration: const InputDecoration(hintText: 'Что обсудили, о чём договорились', border: OutlineInputBorder()),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(onPressed: sending ? null : _addAct, child: const Text('Добавить запись')),
              ),
              const SizedBox(height: 12),
              if (acts.isEmpty) Text('Записей пока нет. Добавьте заметку о звонке или встрече.', style: TextStyle(color: cs.onSurfaceVariant)),
              for (final a in acts) _ActTile(store: store, act: a),
            ],
          ),
        );
      },
    );
  }
}

class _DealRow extends StatelessWidget {
  final CrmStore store;
  final Deal deal;
  const _DealRow({required this.store, required this.deal});

  @override
  Widget build(BuildContext context) {
    final st = deal.stageInfo;
    final due = deal.isOpen && deal.nextDate.isNotEmpty ? contactInfo(deal.nextDate) : null;
    final dl = deal.isOpen && deal.deadline.isNotEmpty ? deadlineInfo(deal.deadline) : null;
    final cs = Theme.of(context).colorScheme;
    Color? bg, fg;
    if (st.kind == 'won') {
      bg = const Color(0xFFDEF3E5);
      fg = const Color(0xFF167A3B);
    } else if (st.kind == 'lost') {
      bg = const Color(0xFFFDE7E5);
      fg = const Color(0xFFB3261E);
    } else {
      bg = cs.primaryContainer;
      fg = cs.onPrimaryContainer;
    }
    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      child: ListTile(
        title: Text(deal.title),
        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (deal.description.isNotEmpty) Text(deal.description, maxLines: 3, overflow: TextOverflow.ellipsis),
          if (deal.photos.isNotEmpty)
            Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: PhotoStrip(api: store.api, photos: deal.photos)),
          if (deal.address.isNotEmpty) Text('📍 ${deal.address}'),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Wrap(spacing: 4, runSpacing: 4, children: [
              Pill(st.name, bg: bg, fg: fg),
              if (dl != null) Pill.due(dl),
              if (due != null) Pill.due(due),
            ]),
          ),
        ]),
        trailing: Text(deal.amount > 0 ? money(deal.amount) : 'Без суммы', style: const TextStyle(fontWeight: FontWeight.w600)),
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => DealForm(store: store, deal: deal))),
      ),
    );
  }
}

class _ActTile extends StatelessWidget {
  final CrmStore store;
  final Act act;
  const _ActTile({required this.store, required this.act});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final system = act.type == 'system';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      leading: Icon(system ? Icons.bolt_outlined : Icons.circle, size: system ? 18 : 10, color: system ? cs.outline : cs.primary),
      title: Text(act.text, style: TextStyle(color: system ? cs.onSurfaceVariant : null)),
      subtitle: Text('${actTypes[act.type] ?? 'Запись'} · ${fmtWhen(act.at)}'),
      trailing: IconButton(
        tooltip: 'Удалить запись',
        icon: const Icon(Icons.close, size: 18),
        onPressed: () async {
          if (!await confirmDialog(context, 'Удалить эту запись?')) return;
          await store.run(() => store.api.deleteAct(act.id), onError: (m) => snack(context, m));
        },
      ),
    );
  }
}
