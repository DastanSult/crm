// Простые проверки без сервера: flutter test
import 'package:flutter_test/flutter_test.dart';
import 'package:minicrm/api.dart';
import 'package:minicrm/models.dart';
import 'package:minicrm/util.dart';

void main() {
  test('адрес сервера приводится к виду http://host:port', () {
    expect(Api.normalize('192.168.1.10:8000/'), 'http://192.168.1.10:8000');
    expect(Api.normalize(' https://crm.local '), 'https://crm.local');
    expect(Api.normalize(''), '');
  });

  test('суммы и падежи', () {
    expect(money(1250000), '1 250 000 сом');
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
}
