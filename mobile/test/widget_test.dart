// Простые проверки без сервера: flutter test
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:minicrm/api.dart';
import 'package:minicrm/models.dart';
import 'package:minicrm/theme.dart';
import 'package:minicrm/util.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('адрес сервера приводится к виду http://host:port', () {
    expect(Api.normalize('192.168.1.10:8000/'), 'http://192.168.1.10:8000');
    expect(Api.normalize(' https://crm.local '), 'https://crm.local');
    expect(Api.normalize(''), '');
  });

  test('суммы и падежи', () {
    expect(money(1250000), '1 250 000 сом');
    expect(plural(1, 'заказ', 'заказа', 'заказов'), 'заказ');
    expect(plural(3, 'заказ', 'заказа', 'заказов'), 'заказа');
    expect(plural(11, 'заказ', 'заказа', 'заказов'), 'заказов');
  });

  test('заказ сотрудника читается из ответа сервера', () {
    final o = WorkOrder.fromJson({
      'id': 'a1', 'title': 'Установка', 'stage': 'won', 'stageName': 'Выполнено', 'mine': true,
      'address': 'ул. Киевская 1', 'clientPhone': '+996 555 000 111',
    });
    expect(o.isDone, isTrue);
    expect(o.mine, isTrue);
    expect(o.deadline, '');
  });

  test('срок в прошлом помечается как просроченный', () {
    expect(deadlineInfo('2000-01-01').kind, DueKind.over);
    expect(deadlineInfo(todayStr()).kind, DueKind.today);
  });

  test('описание и фото заказа читаются, старый сервер без них не ломает приложение', () {
    final o = WorkOrder.fromJson({
      'id': 'a1', 'title': 'Баннер', 'stage': 'work', 'mine': true, 'description': '3×2 м',
      'photos': [{'id': 'p1', 'authorId': 'u1', 'author': 'Азамат', 'createdAt': 1}],
    });
    expect(o.description, '3×2 м');
    expect(o.photos.single.author, 'Азамат');
    final old = Deal.fromJson({'id': 'd', 'clientId': 'c', 'title': 'Без новых полей'});
    expect(old.description, '');
    expect(old.photos, isEmpty);
    expect(Api('crm.local', token: 't').photoUrl('p1', thumb: true), 'http://crm.local/api/photos/p1?thumb=1');
  });

  testWidgets('тема: сначала как на телефоне, кнопка меняет и запоминает, возврат снова следует за телефоном', (t) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeSetting(prefs);
    await t.pumpWidget(ValueListenableBuilder(
      valueListenable: theme,
      builder: (_, mode, _) => MaterialApp(
        theme: ThemeData(), darkTheme: ThemeData.dark(), themeMode: mode, home: Scaffold(body: ThemeButton(theme)),
      ),
    ));
    expect(theme.value, ThemeMode.system);
    await t.tap(find.byType(IconButton));
    await t.pumpAndSettle();
    expect(theme.value, ThemeMode.dark);
    expect(ThemeSetting(prefs).value, ThemeMode.dark); // после перезапуска
    await t.tap(find.byType(IconButton));
    await t.pumpAndSettle();
    expect(theme.value, ThemeMode.system);
    expect(prefs.getString('theme'), isNull);
  });
}
