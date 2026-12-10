enum ProjectStatus { aktif, beklemede, tamamlandi }

extension ProjectStatusX on ProjectStatus {
  String get label => switch (this) {
    ProjectStatus.aktif => 'Devam ediyor',
    ProjectStatus.beklemede => 'Beklemede',
    ProjectStatus.tamamlandi => 'Tamamlandı',
  };
}

DateTime? _dt(Object? v) => v == null ? null : DateTime.fromMillisecondsSinceEpoch(v as int);

class Project {
  Project({
    this.id,
    required this.name,
    this.code = '',
    this.client = '',
    this.location = '',
    this.status = ProjectStatus.aktif,
    this.startDate,
    this.endDate,
    this.description = '',
    this.tmZone,
    DateTime? createdAt,
    DateTime? updatedAt,
    this.noteCount = 0,
    this.photoCount = 0,
  }) : createdAt = createdAt ?? DateTime.now(),
       updatedAt = updatedAt ?? DateTime.now();

  int? id;
  String name, code, client, location, description;
  ProjectStatus status;
  DateTime? startDate, endDate;

  /// ITRF96 3° dilim orta meridyeni (27..45) — CAD/harita aşaması için.
  int? tmZone;
  DateTime createdAt, updatedAt;
  int noteCount, photoCount;

  Map<String, Object?> toMap() => {
    if (id != null) 'id': id,
    'name': name,
    'code': code,
    'client': client,
    'location': location,
    'status': status.name,
    'start_date': startDate?.millisecondsSinceEpoch,
    'end_date': endDate?.millisecondsSinceEpoch,
    'description': description,
    'tm_zone': tmZone,
    'created_at': createdAt.millisecondsSinceEpoch,
    'updated_at': updatedAt.millisecondsSinceEpoch,
  };

  static Project fromMap(Map<String, Object?> m) => Project(
    id: m['id'] as int?,
    name: m['name'] as String,
    code: (m['code'] as String?) ?? '',
    client: (m['client'] as String?) ?? '',
    location: (m['location'] as String?) ?? '',
    status: ProjectStatus.values.firstWhere((s) => s.name == m['status'], orElse: () => ProjectStatus.aktif),
    startDate: _dt(m['start_date']),
    endDate: _dt(m['end_date']),
    description: (m['description'] as String?) ?? '',
    tmZone: m['tm_zone'] as int?,
    createdAt: _dt(m['created_at']),
    updatedAt: _dt(m['updated_at']),
    noteCount: (m['note_count'] as int?) ?? 0,
    photoCount: (m['photo_count'] as int?) ?? 0,
  );
}

class Note {
  Note({
    this.id,
    required this.projectId,
    required this.text,
    this.kind = 'not',
    DateTime? createdAt,
    DateTime? updatedAt,
  }) : createdAt = createdAt ?? DateTime.now(),
       updatedAt = updatedAt ?? DateTime.now();
  int? id;
  final int projectId;
  String text;

  /// 'not' veya 'hesap' (hesaplama ekranından eklenen sonuç).
  String kind;
  DateTime createdAt, updatedAt;

  Map<String, Object?> toMap() => {
    if (id != null) 'id': id,
    'project_id': projectId,
    'text': text,
    'kind': kind,
    'created_at': createdAt.millisecondsSinceEpoch,
    'updated_at': updatedAt.millisecondsSinceEpoch,
  };

  static Note fromMap(Map<String, Object?> m) => Note(
    id: m['id'] as int?,
    projectId: m['project_id'] as int,
    text: m['text'] as String,
    kind: (m['kind'] as String?) ?? 'not',
    createdAt: _dt(m['created_at']),
    updatedAt: _dt(m['updated_at']),
  );
}

class Photo {
  Photo({this.id, required this.projectId, required this.path, this.caption = '', DateTime? createdAt})
    : createdAt = createdAt ?? DateTime.now();
  int? id;
  final int projectId;
  final String path;
  String caption;
  DateTime createdAt;

  Map<String, Object?> toMap() => {
    if (id != null) 'id': id,
    'project_id': projectId,
    'path': path,
    'caption': caption,
    'created_at': createdAt.millisecondsSinceEpoch,
  };

  static Photo fromMap(Map<String, Object?> m) => Photo(
    id: m['id'] as int?,
    projectId: m['project_id'] as int,
    path: m['path'] as String,
    caption: (m['caption'] as String?) ?? '',
    createdAt: _dt(m['created_at']),
  );
}
