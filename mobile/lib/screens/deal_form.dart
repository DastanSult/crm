import 'package:flutter/material.dart';

import '../models.dart';
import '../photos.dart';
import '../store.dart';
import '../util.dart';
import 'client_form.dart';

class DealForm extends StatefulWidget {
  final CrmStore store;
  final Deal? deal;
  final String? presetClientId;
  const DealForm({super.key, required this.store, this.deal, this.presetClientId});

  @override
  State<DealForm> createState() => _DealFormState();
}

class _DealFormState extends State<DealForm> {
  final _key = GlobalKey<FormState>();
  late final TextEditingController title, description, amount, address;
  late final List<Pic> pics; // что сейчас видно в форме; на сервер уходит по «Сохранить»
  final removed = <Photo>[];
  String? savedId; // заказ уже создан, а фото ещё догружаются: повтор не создаст второй
  String? clientId;
  String? assigneeId;
  late String stage;
  String nextDate = '';
  String deadline = '';
  bool busy = false;

  @override
  void initState() {
    super.initState();
    final d = widget.deal;
    savedId = d?.id;
    pics = [for (final p in d?.photos ?? const <Photo>[]) Pic.saved(p)];
    title = TextEditingController(text: d?.title ?? '');
    description = TextEditingController(text: d?.description ?? '');
    amount = TextEditingController(text: (d != null && d.amount > 0) ? '${d.amount}' : '');
    address = TextEditingController(text: d?.address ?? '');
    deadline = d?.deadline ?? '';
    clientId = d?.clientId ?? widget.presetClientId;
    assigneeId = d?.assigneeId;
    stage = d?.stage ?? 'lead';
    nextDate = d?.nextDate ?? '';
  }

  @override
  void dispose() {
    title.dispose();
    description.dispose();
    amount.dispose();
    address.dispose();
    super.dispose();
  }

  Future<void> _pickDate({required bool forDeadline}) async {
    final now = DateTime.now();
    final current = forDeadline ? deadline : nextDate;
    final initial = current.isNotEmpty ? parseD(current) : now;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 5),
    );
    if (picked != null) {
      setState(() {
        if (forDeadline) {
          deadline = dstr(picked);
        } else {
          nextDate = dstr(picked);
        }
      });
    }
  }

  void _quick(int days) => setState(() => nextDate = dstr(DateTime.now().add(Duration(days: days))));

  Future<void> _addPhotos() async {
    final files = await pickPhotos(context);
    if (mounted) setState(() => pics.addAll(files.map(Pic.added)));
  }

  void _removePhoto(Pic p) => setState(() {
        pics.remove(p);
        if (p.photo != null) removed.add(p.photo!);
      });

  Future<void> _save() async {
    if (!_key.currentState!.validate()) return;
    setState(() => busy = true);
    final data = {
      'clientId': clientId,
      'title': title.text.trim(),
      'description': description.text.trim(),
      'amount': int.tryParse(amount.text.trim()) ?? 0,
      'stage': stage,
      'nextDate': nextDate,
      'assigneeId': assigneeId,
      'address': address.text.trim(),
      'deadline': deadline,
    };
    final api = widget.store.api;
    var saved = false;
    final ok = await widget.store.run(
      () async {
        final id = savedId;
        if (id == null) {
          savedId = await api.createDeal(data);
        } else {
          await api.updateDeal(id, data);
        }
        saved = true;
        while (removed.isNotEmpty) {
          await api.deletePhoto(removed.first.id);
          removed.removeAt(0);
        }
        for (var i = 0; i < pics.length; i++) {
          final bytes = pics[i].bytes;
          if (bytes != null) pics[i] = Pic.saved(await api.addPhoto(savedId!, bytes));
        }
      },
      onError: (m) => snack(context, saved ? 'Заказ сохранён, но не все фото загрузились: $m' : m),
    );
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      setState(() => busy = false);
    }
  }

  Future<void> _delete() async {
    final d = widget.deal!;
    if (!await confirmDialog(context, 'Удалить заказ «${d.title}»?')) return;
    final ok = await widget.store.run(() => widget.store.api.deleteDeal(d.id), onError: (m) => snack(context, m));
    if (ok && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.deal != null;
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final clients = widget.store.clients;
        if (clients.isEmpty) {
          return Scaffold(
            appBar: AppBar(title: const Text('Новый заказ')),
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Text('Заказ привязывается к клиенту. Сначала добавьте клиента.', textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ClientForm(store: widget.store))),
                    child: const Text('Добавить клиента'),
                  ),
                ]),
              ),
            ),
          );
        }
        if (clientId != null && widget.store.clientById(clientId!) == null) clientId = null;
        return Scaffold(
          appBar: AppBar(
            title: Text(editing ? 'Заказ' : 'Новый заказ'),
            actions: [
              if (editing) IconButton(tooltip: 'Удалить', icon: const Icon(Icons.delete_outline), onPressed: _delete),
            ],
          ),
          body: Form(
            key: _key,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                TextFormField(
                  controller: title,
                  decoration: const InputDecoration(labelText: 'Название *', hintText: 'Например, баннер 3×2 м для кофейни', border: OutlineInputBorder()),
                  validator: (v) => (v ?? '').trim().isEmpty ? 'Укажите название заказа' : null,
                  maxLength: 160,
                ),
                const SizedBox(height: 4),
                DropdownButtonFormField<String>(
                  initialValue: clientId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Клиент *', border: OutlineInputBorder()),
                  items: [for (final c in clients) DropdownMenuItem(value: c.id, child: Text(c.label, overflow: TextOverflow.ellipsis))],
                  onChanged: (v) => setState(() => clientId = v),
                  validator: (v) => v == null ? 'Выберите клиента' : null,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: description,
                  minLines: 3,
                  maxLines: 8,
                  maxLength: 4000,
                  decoration: const InputDecoration(
                    labelText: 'Описание (видит сотрудник)',
                    hintText: 'Что сделать: размер, материал, количество, монтаж',
                    alignLabelWithHint: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 4),
                Text('Фото и макеты (видит сотрудник)', style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                const SizedBox(height: 8),
                PhotoGrid(api: widget.store.api, pics: pics, busy: busy, onAdd: _addPhotos, onDelete: _removePhoto),
                const SizedBox(height: 20),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: TextFormField(
                      controller: amount,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Сумма, $currency', border: OutlineInputBorder()),
                      validator: (v) {
                        final t = (v ?? '').trim();
                        if (t.isEmpty) return null;
                        final n = int.tryParse(t);
                        return (n == null || n < 0) ? 'Только целое число' : null;
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: stage,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Стадия', border: OutlineInputBorder()),
                      items: [for (final s in stages) DropdownMenuItem(value: s.id, child: Text(s.name))],
                      onChanged: (v) => setState(() => stage = v ?? stage),
                    ),
                  ),
                ]),
                const SizedBox(height: 16),
                DropdownButtonFormField<String?>(
                  initialValue: widget.store.users.any((u) => u.id == assigneeId) ? assigneeId : null,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Ответственный', border: OutlineInputBorder(), prefixIcon: Icon(Icons.person_outline)),
                  items: [
                    const DropdownMenuItem<String?>(value: null, child: Text('— не назначен —')),
                    for (final u in widget.store.users.where((u) => u.active || u.id == assigneeId))
                      DropdownMenuItem<String?>(value: u.id, child: Text(u.name + (u.isAdmin ? ' (админ)' : ''))),
                  ],
                  onChanged: (v) => setState(() => assigneeId = v),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: address,
                  maxLength: 300,
                  decoration: const InputDecoration(
                    labelText: 'Адрес',
                    hintText: 'Куда доставить / где выполнить',
                    prefixIcon: Icon(Icons.place_outlined),
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 4),
                InkWell(
                  onTap: () => _pickDate(forDeadline: true),
                  child: InputDecorator(
                    decoration: InputDecoration(
                      labelText: 'Дедлайн',
                      border: const OutlineInputBorder(),
                      suffixIcon: deadline.isEmpty
                          ? const Icon(Icons.event_outlined)
                          : IconButton(icon: const Icon(Icons.clear), onPressed: () => setState(() => deadline = '')),
                    ),
                    child: Text(deadline.isEmpty ? 'Не задан' : '${fmtDate(deadline)} ($deadline)'),
                  ),
                ),
                const SizedBox(height: 16),
                InkWell(
                  onTap: () => _pickDate(forDeadline: false),
                  child: InputDecorator(
                    decoration: InputDecoration(
                      labelText: 'Следующий контакт',
                      border: const OutlineInputBorder(),
                      suffixIcon: nextDate.isEmpty
                          ? const Icon(Icons.calendar_today_outlined)
                          : IconButton(icon: const Icon(Icons.clear), onPressed: () => setState(() => nextDate = '')),
                    ),
                    child: Text(nextDate.isEmpty ? 'Не задан' : '${fmtDate(nextDate)} ($nextDate)'),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(spacing: 6, children: [
                  ActionChip(label: const Text('Завтра'), onPressed: () => _quick(1)),
                  ActionChip(label: const Text('Через 3 дня'), onPressed: () => _quick(3)),
                  ActionChip(label: const Text('Через неделю'), onPressed: () => _quick(7)),
                ]),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: busy ? null : _save,
                  child: Text(busy ? 'Сохраняю…' : (editing ? 'Сохранить' : 'Добавить заказ')),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
