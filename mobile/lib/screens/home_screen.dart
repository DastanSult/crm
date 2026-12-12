import 'package:flutter/material.dart';

import '../models.dart';
import '../photos.dart';
import '../session.dart';
import '../store.dart';
import '../theme.dart';
import '../util.dart';
import 'client_form.dart';
import 'client_screen.dart';
import 'deal_form.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  final CrmStore store;
  final Session session;
  const HomeScreen({super.key, required this.store, required this.session});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int tab = 0;
  bool dueOnly = false;
  String kindFilter = 'all'; // all | regular | once
  String q = '';
  bool searching = false;
  final searchCtl = TextEditingController();

  CrmStore get store => widget.store;

  @override
  void dispose() {
    searchCtl.dispose();
    super.dispose();
  }

  void openSettings() => Navigator.push(context, MaterialPageRoute(builder: (_) => SettingsScreen(store: store, session: widget.session)));

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        return Scaffold(
          appBar: AppBar(
            title: searching
                ? TextField(
                    controller: searchCtl,
                    autofocus: true,
                    decoration: const InputDecoration(hintText: 'Имя, телефон, заказ', border: InputBorder.none),
                    onChanged: (v) => setState(() => q = v.trim().toLowerCase()),
                  )
                : const Text('Мини CRM'),
            actions: [
              IconButton(
                tooltip: searching ? 'Закрыть поиск' : 'Поиск',
                icon: Icon(searching ? Icons.close : Icons.search),
                onPressed: () => setState(() {
                  searching = !searching;
                  if (!searching) {
                    q = '';
                    searchCtl.clear();
                  }
                }),
              ),
              ThemeButton(widget.session.theme),
              IconButton(tooltip: 'Настройки', icon: const Icon(Icons.settings_outlined), onPressed: openSettings),
            ],
          ),
          body: Column(
            children: [
              if (store.error != null) _ErrorBanner(text: store.error!, onSettings: openSettings, onRetry: store.refresh),
              if (store.loaded && (store.clients.isNotEmpty || store.deals.isNotEmpty)) _Summary(store: store, dueOnly: dueOnly, onDue: () => setState(() {
                    dueOnly = !dueOnly;
                    if (dueOnly) tab = 0;
                  })),
              Expanded(
                child: !store.loaded
                    ? const Center(child: CircularProgressIndicator())
                    : (store.clients.isEmpty && store.deals.isEmpty)
                        ? _Empty(store: store)
                        : (tab == 0 ? _Board(store: store, q: q, dueOnly: dueOnly) : _ClientList(store: store, q: q, kind: kindFilter, onKind: (k) => setState(() => kindFilter = k))),
              ),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            icon: const Icon(Icons.add),
            label: Text(tab == 0 ? 'Заказ' : 'Клиент'),
            onPressed: () {
              if (tab == 0) {
                Navigator.push(context, MaterialPageRoute(builder: (_) => DealForm(store: store)));
              } else {
                Navigator.push(context, MaterialPageRoute(builder: (_) => ClientForm(store: store)));
              }
            },
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: tab,
            onDestinationSelected: (i) => setState(() => tab = i),
            destinations: const [
              NavigationDestination(icon: Icon(Icons.view_kanban_outlined), selectedIcon: Icon(Icons.view_kanban), label: 'Воронка'),
              NavigationDestination(icon: Icon(Icons.people_outline), selectedIcon: Icon(Icons.people), label: 'Клиенты'),
            ],
          ),
        );
      },
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  final String text;
  final VoidCallback onSettings;
  final Future<void> Function() onRetry;
  const _ErrorBanner({required this.text, required this.onSettings, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      color: cs.errorContainer,
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      child: Row(children: [
        Expanded(child: Text(text, style: TextStyle(color: cs.onErrorContainer))),
        TextButton(onPressed: onRetry, child: const Text('Повторить')),
        TextButton(onPressed: onSettings, child: const Text('Адрес')),
      ]),
    );
  }
}

class _Summary extends StatelessWidget {
  final CrmStore store;
  final bool dueOnly;
  final VoidCallback onDue;
  const _Summary({required this.store, required this.dueOnly, required this.onDue});

  @override
  Widget build(BuildContext context) {
    final open = store.openDeals;
    final won = store.wonThisMonth;
    final due = store.dueDeals;
    final t = todayStr();
    final over = due.where((d) => d.nextDate.compareTo(t) < 0).length;
    final cs = Theme.of(context).colorScheme;

    Widget tile(String label, String value, String sub, {VoidCallback? onTap, bool selected = false, bool alert = false}) {
      return Card(
        margin: EdgeInsets.zero,
        color: selected ? cs.primaryContainer : null,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Container(
            width: 158,
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              const SizedBox(height: 2),
              Text(value, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: alert ? cs.error : null)),
              Text(sub, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant), maxLines: 1, overflow: TextOverflow.ellipsis),
            ]),
          ),
        ),
      );
    }

    return SizedBox(
      height: 96,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        children: [
          tile('Клиенты', '${store.clients.length}', '${store.clients.where((c) => c.isRegular).length} постоянных · ${store.clients.where((c) => !c.isRegular).length} одноразовых'),
          const SizedBox(width: 8),
          tile('В воронке', money(store.openAmount), '${open.length} ${plural(open.length, 'открытый заказ', 'открытых заказа', 'открытых заказов')}'),
          const SizedBox(width: 8),
          tile('Выполнено в месяце', money(won.fold<int>(0, (s, d) => s + d.amount)), '${won.length} ${plural(won.length, 'заказ', 'заказа', 'заказов')}'),
          const SizedBox(width: 8),
          tile('Нужно связаться', '${due.length}', due.isEmpty ? 'всё под контролем' : (over > 0 ? 'просрочено: $over' : 'нажмите — фильтр'),
              onTap: onDue, selected: dueOnly, alert: over > 0),
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  final CrmStore store;
  const _Empty({required this.store});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Здесь будут ваши клиенты и заказы', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600), textAlign: TextAlign.center),
          const SizedBox(height: 8),
          const Text('Добавьте первого клиента, затем заведите для него заказ. Или загрузите примеры, чтобы посмотреть, как всё выглядит.', textAlign: TextAlign.center),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ClientForm(store: store))),
            child: const Text('Добавить клиента'),
          ),
          TextButton(
            onPressed: () => store.run(store.api.seedDemo, onError: (m) => snack(context, m)),
            child: const Text('Загрузить примеры'),
          ),
        ]),
      ),
    );
  }
}

// ---------------- воронка ----------------
class _Board extends StatelessWidget {
  final CrmStore store;
  final String q;
  final bool dueOnly;
  const _Board({required this.store, required this.q, required this.dueOnly});

  bool _match(Deal d) {
    if (dueOnly) {
      final t = todayStr();
      if (!(d.isOpen && d.nextDate.isNotEmpty && d.nextDate.compareTo(t) <= 0)) return false;
    }
    if (q.isEmpty) return true;
    final c = store.clientById(d.clientId);
    return '${d.title} ${d.description} ${d.address} ${c?.name ?? ''} ${c?.company ?? ''}'.toLowerCase().contains(q);
  }

  @override
  Widget build(BuildContext context) {
    final deals = store.deals.where(_match).toList();
    return DefaultTabController(
      length: stages.length,
      child: Column(children: [
        TabBar(
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [
            for (final s in stages) Tab(text: '${s.name} ${deals.where((d) => d.stage == s.id).length}'),
          ],
        ),
        Expanded(
          child: TabBarView(children: [
            for (final s in stages) _StageList(store: store, stage: s, deals: deals.where((d) => d.stage == s.id).toList()),
          ]),
        ),
      ]),
    );
  }
}

class _StageList extends StatelessWidget {
  final CrmStore store;
  final Stage stage;
  final List<Deal> deals;
  const _StageList({required this.store, required this.stage, required this.deals});

  @override
  Widget build(BuildContext context) {
    final list = [...deals];
    if (stage.isOpen) {
      list.sort((a, b) {
        final ad = a.nextDate.isEmpty ? '9999' : a.nextDate;
        final bd = b.nextDate.isEmpty ? '9999' : b.nextDate;
        return ad == bd ? b.updatedAt.compareTo(a.updatedAt) : ad.compareTo(bd);
      });
    } else {
      list.sort((a, b) => (b.closedAt ?? 0).compareTo(a.closedAt ?? 0));
    }
    final sum = list.fold<int>(0, (s, d) => s + d.amount);
    if (list.isEmpty) return const Center(child: Text('Пусто'));
    return RefreshIndicator(
      onRefresh: store.refresh,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
        itemCount: list.length + 1,
        itemBuilder: (context, i) {
          if (i == 0) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 8, left: 4),
              child: Text('${list.length} ${plural(list.length, 'заказ', 'заказа', 'заказов')} · ${sum == 0 ? '—' : money(sum)}',
                  style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            );
          }
          return DealCard(store: store, deal: list[i - 1]);
        },
      ),
    );
  }
}

class DealCard extends StatelessWidget {
  final CrmStore store;
  final Deal deal;
  const DealCard({super.key, required this.store, required this.deal});

  @override
  Widget build(BuildContext context) {
    final c = store.clientById(deal.clientId);
    final due = deal.isOpen && deal.nextDate.isNotEmpty ? contactInfo(deal.nextDate) : null;
    final dl = deal.isOpen && deal.deadline.isNotEmpty ? deadlineInfo(deal.deadline) : null;
    final idx = stages.indexWhere((s) => s.id == deal.stage);
    final cs = Theme.of(context).colorScheme;

    void move(String stage) => store.run(() => store.api.moveDeal(deal.id, stage), onError: (m) => snack(context, m));

    final actions = <Widget>[];
    if (deal.isOpen) {
      if (idx > 0) {
        actions.add(IconButton(
          tooltip: 'Назад: ${stages[idx - 1].name}',
          icon: const Icon(Icons.chevron_left),
          onPressed: () => move(stages[idx - 1].id),
        ));
      }
      final next = stages[idx + 1];
      actions.add(FilledButton.tonal(
        onPressed: () => move(next.id),
        child: Text(next.kind == 'won' ? 'Выполнено ✓' : '${next.name} →'),
      ));
      actions.add(const Spacer());
      actions.add(TextButton(
        style: TextButton.styleFrom(foregroundColor: cs.error),
        onPressed: () => move('lost'),
        child: const Text('Отменить'),
      ));
    } else {
      actions.add(TextButton(onPressed: () => move('work'), child: const Text('Вернуть в работу')));
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => DealForm(store: store, deal: deal))),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Text(deal.title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
            ),
            const SizedBox(height: 2),
            GestureDetector(
              onTap: c == null ? null : () => Navigator.push(context, MaterialPageRoute(builder: (_) => ClientScreen(store: store, clientId: c.id))),
              child: Text(c?.label ?? 'Клиент удалён', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
            ),
            if (deal.description.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6, right: 6),
                child: Text(deal.description, maxLines: 3, overflow: TextOverflow.ellipsis),
              ),
            if (deal.photos.isNotEmpty)
              Padding(padding: const EdgeInsets.only(top: 8, bottom: 2, right: 6), child: PhotoStrip(api: store.api, photos: deal.photos)),
            if (deal.assigneeId != null)
              Padding(
                padding: const EdgeInsets.only(top: 4, right: 6),
                child: Row(children: [
                  Icon(Icons.person_outline, size: 15, color: cs.onSurfaceVariant),
                  const SizedBox(width: 4),
                  Expanded(child: Text(store.userName(deal.assigneeId), style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13))),
                ]),
              ),
            if (deal.address.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4, right: 6),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(Icons.place_outlined, size: 15, color: cs.onSurfaceVariant),
                  const SizedBox(width: 4),
                  Expanded(child: Text(deal.address, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13))),
                ]),
              ),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Text(deal.amount > 0 ? money(deal.amount) : 'Без суммы', style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
            if (dl != null || due != null)
              Padding(
                padding: const EdgeInsets.only(top: 6, right: 6),
                child: Wrap(spacing: 6, runSpacing: 4, children: [
                  if (dl != null) Pill.due(dl),
                  if (due != null) Pill.due(due),
                ]),
              ),
            Row(children: actions),
          ]),
        ),
      ),
    );
  }
}

// ---------------- клиенты ----------------
class _ClientList extends StatelessWidget {
  final CrmStore store;
  final String q;
  final String kind;
  final void Function(String) onKind;
  const _ClientList({required this.store, required this.q, required this.kind, required this.onKind});

  bool _match(Client c) {
    if (q.isEmpty) return true;
    final hay = '${c.name} ${c.phone} ${c.email} ${c.company} ${c.source} ${c.note}'.toLowerCase();
    if (hay.contains(q)) return true;
    final dq = q.replaceAll(RegExp(r'\D'), '');
    return dq.length >= 3 && c.phone.replaceAll(RegExp(r'\D'), '').contains(dq);
  }

  @override
  Widget build(BuildContext context) {
    final found = store.clients.where(_match).toList();
    final regular = found.where((c) => c.isRegular).length;
    final counts = {'all': found.length, 'regular': regular, 'once': found.length - regular};
    final list = found.where((c) => kind == 'all' || (kind == 'regular') == c.isRegular).toList()
      ..sort((a, b) => store.lastContact(b).compareTo(store.lastContact(a)));
    final cs = Theme.of(context).colorScheme;
    final chips = Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Wrap(spacing: 8, children: [
        for (final e in const [('all', 'Все'), ('regular', 'Постоянные'), ('once', 'Одноразовые')])
          ChoiceChip(label: Text('${e.$2} ${counts[e.$1]}'), selected: kind == e.$1, onSelected: (_) => onKind(e.$1)),
      ]),
    );
    if (list.isEmpty) {
      return Column(children: [chips, const Expanded(child: Center(child: Text('Никого не нашли')))]);
    }
    return RefreshIndicator(
      onRefresh: store.refresh,
      child: ListView.separated(
        padding: const EdgeInsets.only(bottom: 96),
        itemCount: list.length + 1,
        separatorBuilder: (_, i) => i == 0 ? const SizedBox.shrink() : const Divider(height: 1),
        itemBuilder: (context, i) {
          if (i == 0) return chips;
          final c = list[i - 1];
          final open = store.dealsOf(c.id).where((d) => d.isOpen).toList();
          final sum = open.fold<int>(0, (s, d) => s + d.amount);
          return ListTile(
            title: Row(children: [
              Flexible(child: Text(c.name, style: const TextStyle(fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis)),
              const SizedBox(width: 6),
              Pill(c.kindName, bg: c.isRegular ? cs.primaryContainer : null, fg: c.isRegular ? cs.onPrimaryContainer : null),
            ]),
            subtitle: Text([c.company, c.phone].where((e) => e.isNotEmpty).join(' · ')),
            trailing: open.isEmpty
                ? null
                : Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Text(money(sum), style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text('${open.length} ${plural(open.length, 'заказ', 'заказа', 'заказов')}', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                  ]),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ClientScreen(store: store, clientId: c.id))),
          );
        },
      ),
    );
  }
}
