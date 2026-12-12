import 'package:flutter/material.dart';

const currency = 'сом';

String money(num n) {
  final v = n.round();
  final s = v.abs().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(' ');
    b.write(s[i]);
  }
  return '${v < 0 ? '-' : ''}$b $currency';
}

String _two(int n) => n.toString().padLeft(2, '0');
String dstr(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${_two(d.month)}-${_two(d.day)}';
String todayStr() => dstr(DateTime.now());
DateTime parseD(String s) {
  final p = s.split('-').map(int.parse).toList();
  return DateTime(p[0], p[1], p[2]);
}

const _months = ['янв', 'фев', 'мар', 'апр', 'мая', 'июн', 'июл', 'авг', 'сен', 'окт', 'ноя', 'дек'];
String fmtDate(String s) {
  final d = parseD(s);
  return '${d.day} ${_months[d.month - 1]}';
}

String fmtWhen(int ts) {
  final d = DateTime.fromMillisecondsSinceEpoch(ts);
  final now = DateTime.now();
  final t = '${_two(d.hour)}:${_two(d.minute)}';
  if (dstr(d) == dstr(now)) return 'сегодня, $t';
  if (dstr(d) == dstr(now.subtract(const Duration(days: 1)))) return 'вчера, $t';
  final y = d.year != now.year ? ' ${d.year}' : '';
  return '${d.day} ${_months[d.month - 1]}$y, $t';
}

String plural(int n, String a, String b, String c) {
  final k = n.abs() % 100;
  final m = k % 10;
  if (k > 10 && k < 20) return c;
  if (m > 1 && m < 5) return b;
  if (m == 1) return a;
  return c;
}

Due contactInfo(String s) {
  final d = dueInfo(s);
  return Due(d.kind, 'связь: ${d.text}');
}

Due deadlineInfo(String s) {
  final t = todayStr();
  if (s.compareTo(t) < 0) {
    final days = parseD(t).difference(parseD(s)).inDays;
    return Due(DueKind.over, 'срок прошёл $days дн.');
  }
  if (s == t) return Due(DueKind.today, 'срок: сегодня');
  return Due(DueKind.later, 'срок: ${fmtDate(s)}');
}

enum DueKind { over, today, later }

class Due {
  final DueKind kind;
  final String text;
  Due(this.kind, this.text);
}

Due dueInfo(String s) {
  final t = todayStr();
  if (s.compareTo(t) < 0) {
    final days = parseD(t).difference(parseD(s)).inDays;
    return Due(DueKind.over, 'просрочено $days дн.');
  }
  if (s == t) return Due(DueKind.today, 'сегодня');
  return Due(DueKind.later, fmtDate(s));
}

class Pill extends StatelessWidget {
  final String text;
  final Color? bg, fg;
  const Pill(this.text, {super.key, this.bg, this.fg});

  factory Pill.due(Due d) => switch (d.kind) {
        DueKind.over => Pill(d.text, bg: const Color(0xFFFDE7E5), fg: const Color(0xFFB3261E)),
        DueKind.today => Pill(d.text, bg: const Color(0xFFFCEFD3), fg: const Color(0xFF9A5B00)),
        DueKind.later => Pill(d.text),
      };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg ?? cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(text, style: TextStyle(fontSize: 12, color: fg ?? cs.onSurfaceVariant)),
    );
  }
}

void snack(BuildContext context, String msg) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg)));
}

Future<bool> confirmDialog(BuildContext context, String text, {String action = 'Удалить'}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      content: Text(text),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Отмена')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(action)),
      ],
    ),
  );
  return r ?? false;
}
