class Stage {
  final String id;
  final String name;
  final String kind; // open | won | lost
  const Stage(this.id, this.name, this.kind);
  bool get isOpen => kind == 'open';
}

const stages = <Stage>[
  Stage('lead', 'Новые', 'open'),
  Stage('work', 'В работе', 'open'),
  Stage('offer', 'Предложение', 'open'),
  Stage('won', 'Выполнено', 'won'),
  Stage('lost', 'Отменено', 'lost'),
];

Stage stageById(String id) =>
    stages.firstWhere((s) => s.id == id, orElse: () => stages.first);

const actTypes = <String, String>{
  'note': 'Заметка',
  'call': 'Звонок',
  'meet': 'Встреча',
  'msg': 'Сообщение',
  'system': 'Событие',
};

const clientKinds = <String, String>{
  'regular': 'Постоянный',
  'once': 'Одноразовый',
};

const sourceSuggestions = [
  'Instagram', 'WhatsApp', 'Рекомендация', 'Сайт', 'Звонок', 'Другое',
];

class Client {
  final String id;
  final String name, phone, email, company, source, note, kind;
  final bool demo;
  final int createdAt;

  Client.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        name = (j['name'] ?? '') as String,
        phone = (j['phone'] ?? '') as String,
        email = (j['email'] ?? '') as String,
        company = (j['company'] ?? '') as String,
        source = (j['source'] ?? '') as String,
        kind = (j['kind'] ?? 'once') as String,
        note = (j['note'] ?? '') as String,
        demo = (j['demo'] ?? false) as bool,
        createdAt = (j['createdAt'] ?? 0) as int;

  bool get isRegular => kind == 'regular';
  String get kindName => clientKinds[kind] ?? clientKinds['once']!;

  String get label => company.isEmpty ? name : '$name · $company';
}

class Photo {
  final String id, authorId, author;
  final int createdAt;

  Photo.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        authorId = (j['authorId'] ?? '') as String,
        author = (j['author'] ?? '') as String,
        createdAt = ((j['createdAt'] ?? 0) as num).toInt();

  static List<Photo> list(dynamic j) => [for (final p in (j as List? ?? const [])) Photo.fromJson(p as Map<String, dynamic>)];
}

class Deal {
  final String id, clientId, title, description, stage, nextDate, address, deadline;
  final List<Photo> photos;
  final String? assigneeId;
  final int amount;
  final int? closedAt;
  final int updatedAt;

  Deal.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        clientId = j['clientId'] as String,
        title = (j['title'] ?? '') as String,
        description = (j['description'] ?? '') as String,
        photos = Photo.list(j['photos']),
        stage = (j['stage'] ?? 'lead') as String,
        nextDate = (j['nextDate'] ?? '') as String,
        address = (j['address'] ?? '') as String,
        deadline = (j['deadline'] ?? '') as String,
        assigneeId = j['assigneeId'] as String?,
        amount = ((j['amount'] ?? 0) as num).toInt(),
        closedAt = (j['closedAt'] as num?)?.toInt(),
        updatedAt = ((j['updatedAt'] ?? 0) as num).toInt();

  Stage get stageInfo => stageById(stage);
  bool get isOpen => stageInfo.isOpen;
}

class Act {
  final String id, clientId, type, text;
  final String? dealId;
  final int at;

  Act.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        clientId = j['clientId'] as String,
        dealId = j['dealId'] as String?,
        type = (j['type'] ?? 'note') as String,
        text = (j['text'] ?? '') as String,
        at = ((j['at'] ?? 0) as num).toInt();
}

class AppUser {
  final String id, name, login, role;
  final bool active;

  AppUser.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        name = (j['name'] ?? '') as String,
        login = (j['login'] ?? '') as String,
        role = (j['role'] ?? 'employee') as String,
        active = (j['active'] ?? true) as bool;

  bool get isAdmin => role == 'admin';
}

/// Заказ глазами сотрудника: без сумм и заметок.
class WorkOrder {
  final String id, title, description, address, deadline, stage, stageName;
  final List<Photo> photos;
  final String clientName, clientPhone, clientCompany;
  final bool mine;

  WorkOrder.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        title = (j['title'] ?? '') as String,
        description = (j['description'] ?? '') as String,
        photos = Photo.list(j['photos']),
        address = (j['address'] ?? '') as String,
        deadline = (j['deadline'] ?? '') as String,
        stage = (j['stage'] ?? 'lead') as String,
        stageName = (j['stageName'] ?? '') as String,
        clientName = (j['clientName'] ?? '') as String,
        clientPhone = (j['clientPhone'] ?? '') as String,
        clientCompany = (j['clientCompany'] ?? '') as String,
        mine = (j['mine'] ?? false) as bool;

  bool get isDone => stage == 'won';
}
