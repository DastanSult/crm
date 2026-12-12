import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../models.dart';
import '../photos.dart';
import '../session.dart';
import '../theme.dart';
import '../util.dart';

/// Экран сотрудника: свободные заказы, свои, готовые. Никаких сумм и лишних данных.
class WorkScreen extends StatefulWidget {
  final Session session;
  const WorkScreen({super.key, required this.session});

  @override
  State<WorkScreen> createState() => _WorkScreenState();
}

class _WorkScreenState extends State<WorkScreen> {
  List<WorkOrder> orders = [];
  bool loaded = false;
  String? error;
  final busy = <String>{};
  Timer? _timer;

  Api get api => widget.session.api;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (busy.isEmpty) _load();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final list = await api.workOrders();
      orders = list.map((e) => WorkOrder.fromJson(e as Map<String, dynamic>)).toList();
      error = null;
    } on ApiException catch (e) {
      if (e.unauthorized) {
        widget.session.expire();
        return;
      }
      error = e.message;
    }
    loaded = true;
    if (mounted) setState(() {});
  }

  Future<void> _act(WorkOrder o, Future<void> Function() call, String okMsg, {String? ask}) async {
    if (busy.contains(o.id)) return;
    if (ask != null && !await confirmDialog(context, ask, action: 'Да')) return;
    setState(() => busy.add(o.id));
    try {
      await call();
      if (mounted) snack(context, okMsg);
    } on ApiException catch (e) {
      if (e.unauthorized) {
        widget.session.expire();
        return;
      }
      if (mounted) snack(context, e.message);
    }
    busy.remove(o.id);
    await _load();
  }

  Future<void> _addPhotos(WorkOrder o) async {
    final files = await pickPhotos(context);
    if (files.isEmpty || !mounted) return;
    await _act(o, () async {
      for (final f in files) {
        await api.addPhoto(o.id, f);
      }
    }, 'Фото добавлено');
  }

  void _logout() async {
    if (!await confirmDialog(context, 'Выйти из аккаунта?', action: 'Выйти')) return;
    await widget.session.logout();
  }

  @override
  Widget build(BuildContext context) {
    final free = orders.where((o) => !o.mine).toList();
    final mine = orders.where((o) => o.mine && !o.isDone).toList();
    final done = orders.where((o) => o.mine && o.isDone).toList();
    final tabsData = [('Свободные', free), ('Мои', mine), ('Готово', done)];

    return DefaultTabController(
      length: 3,
      child: Builder(builder: (context) {
        return Scaffold(
          appBar: AppBar(
            title: const Text('Мои заказы'),
            actions: [
              Center(child: Text(widget.session.user?.name ?? '', style: Theme.of(context).textTheme.bodySmall)),
              ThemeButton(widget.session.theme),
              IconButton(tooltip: 'Выйти', icon: const Icon(Icons.logout), onPressed: _logout),
            ],
            bottom: TabBar(tabs: [for (final t in tabsData) Tab(text: '${t.$1} ${t.$2.length}')]),
          ),
          body: Column(children: [
            if (error != null)
              Container(
                width: double.infinity,
                color: Theme.of(context).colorScheme.errorContainer,
                padding: const EdgeInsets.all(10),
                child: Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer)),
              ),
            Expanded(
              child: !loaded
                  ? const Center(child: CircularProgressIndicator())
                  : TabBarView(children: [
                      _list(free, 'Свободных заказов нет'),
                      _list(mine, 'У вас нет заказов в работе.\nВозьмите что-нибудь из «Свободных».'),
                      _list(done, 'Пока нет выполненных заказов'),
                    ]),
            ),
          ]),
        );
      }),
    );
  }

  Widget _list(List<WorkOrder> list, String empty) {
    return RefreshIndicator(
      onRefresh: _load,
      child: list.isEmpty
          ? ListView(children: [
              Padding(padding: const EdgeInsets.all(48), child: Center(child: Text(empty, textAlign: TextAlign.center))),
            ])
          : ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: list.length,
              itemBuilder: (_, i) => _OrderCard(
                order: list[i],
                busy: busy.contains(list[i].id),
                api: api,
                userId: widget.session.user?.id ?? '',
                onAddPhoto: () => _addPhotos(list[i]),
                onDeletePhoto: (p) => _act(list[i], () => api.deletePhoto(p.id), 'Фото удалено', ask: 'Удалить это фото?'),
                onTake: () => _act(list[i], () => api.takeOrder(list[i].id), 'Заказ взят в работу'),
                onDone: () => _act(list[i], () => api.doneOrder(list[i].id), 'Отмечено: сделано',
                    ask: 'Отметить заказ «${list[i].title}» как выполненный?'),
                onRelease: () => _act(list[i], () => api.releaseOrder(list[i].id), 'Заказ возвращён',
                    ask: 'Вернуть заказ другим сотрудникам?'),
              ),
            ),
    );
  }
}

class _OrderCard extends StatelessWidget {
  final WorkOrder order;
  final bool busy;
  final Api api;
  final String userId;
  final VoidCallback onTake, onDone, onRelease, onAddPhoto;
  final void Function(Photo) onDeletePhoto;
  const _OrderCard({
    required this.order,
    required this.busy,
    required this.api,
    required this.userId,
    required this.onTake,
    required this.onDone,
    required this.onRelease,
    required this.onAddPhoto,
    required this.onDeletePhoto,
  });

  Future<void> _open(BuildContext context, String url) async {
    try {
      if (!await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication) && context.mounted) snack(context, 'Не удалось открыть');
    } catch (_) {
      if (context.mounted) snack(context, 'Не удалось открыть');
    }
  }

  @override
  Widget build(BuildContext context) {
    final o = order;
    final cs = Theme.of(context).colorScheme;
    final dl = o.deadline.isNotEmpty && !o.isDone ? deadlineInfo(o.deadline) : null;
    final tel = o.clientPhone.replaceAll(RegExp(r'[^\d+]'), '');
    final who = [o.clientName, o.clientCompany].where((e) => e.isNotEmpty).join(' · ');

    Widget actions;
    if (o.isDone) {
      actions = const Pill('Выполнено ✓', bg: Color(0xFFDEF3E5), fg: Color(0xFF167A3B));
    } else if (o.mine) {
      actions = Row(children: [
        Expanded(
          child: FilledButton(
            onPressed: busy ? null : onDone,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48), backgroundColor: const Color(0xFF167A3B), foregroundColor: Colors.white),
            child: const Text('Сделал ✓'),
          ),
        ),
        const SizedBox(width: 8),
        TextButton(onPressed: busy ? null : onRelease, child: const Text('Отказаться')),
      ]);
    } else {
      actions = FilledButton(
        onPressed: busy ? null : onTake,
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        child: const Text('Взять в работу'),
      );
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(o.title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          if (o.description.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(o.description, style: const TextStyle(fontSize: 15))),
          if (o.photos.isNotEmpty || o.mine)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: PhotoGrid(
                api: api,
                pics: [for (final p in o.photos) Pic.saved(p)],
                busy: busy,
                onAdd: o.mine ? onAddPhoto : null,
                canDelete: (p) => o.mine && p.photo?.authorId == userId,
                onDelete: (p) => onDeletePhoto(p.photo!),
              ),
            ),
          if (o.address.isNotEmpty) ...[
            const SizedBox(height: 8),
            InkWell(
              onTap: () => _open(context, 'https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(o.address)}'),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.place_outlined, size: 18, color: cs.primary),
                const SizedBox(width: 4),
                Expanded(child: Text(o.address, style: TextStyle(color: cs.primary))),
              ]),
            ),
          ],
          if (who.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(who, style: TextStyle(color: cs.onSurfaceVariant))),
          if (tel.length >= 5)
            InkWell(
              onTap: () => _open(context, 'tel:$tel'),
              child: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(children: [
                  Icon(Icons.call, size: 18, color: cs.primary),
                  const SizedBox(width: 4),
                  Text(o.clientPhone, style: TextStyle(color: cs.primary)),
                ]),
              ),
            ),
          if (dl != null) Padding(padding: const EdgeInsets.only(top: 8), child: Pill.due(dl)),
          const SizedBox(height: 12),
          actions,
        ]),
      ),
    );
  }
}
