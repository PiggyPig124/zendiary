enum InformationStatus {
  unverified('未记录核查'),
  tentative('大纲暂定'),
  confirmed('已确认'),
  awaiting('待公布');

  final String label;
  const InformationStatus(this.label);

  static InformationStatus parse(dynamic value) => values.firstWhere(
    (status) => status.name == value,
    orElse: () => unverified,
  );
}

/// Optional context belongs to the task and survives completion and backups.
/// Historical notes never imply a fresh verification.
class TaskContext {
  final String course;
  final InformationStatus informationStatus;
  final DateTime? verifiedAt;
  final String sourceUrl;
  final String sourceNote;
  final String progress;
  final String nextStep;
  final List<String> resources;
  final DateTime? progressUpdatedAt;
  final List<String> changes;

  const TaskContext({
    this.course = '',
    this.informationStatus = InformationStatus.unverified,
    this.verifiedAt,
    this.sourceUrl = '',
    this.sourceNote = '',
    this.progress = '',
    this.nextStep = '',
    this.resources = const [],
    this.progressUpdatedAt,
    this.changes = const [],
  });

  static String courseFrom(String title, Iterable<String> tags) {
    final pattern = RegExp(r'\b[A-Z]{2,4}\d{4}[A-Z]?\b');
    return pattern.firstMatch(title.toUpperCase())?.group(0) ??
        tags
            .map((tag) => pattern.firstMatch(tag.toUpperCase())?.group(0))
            .whereType<String>()
            .firstOrNull ??
        '';
  }

  factory TaskContext.fromLegacy(
    String title,
    List<String> notes,
    List<String> tags,
  ) {
    final links = RegExp(
      r'https?://[^\s<>（）、，；]+',
    ).allMatches(notes.join('\n')).map((match) => match.group(0)!).toList();
    return TaskContext(
      course: courseFrom(title, tags),
      sourceUrl: links.isEmpty ? '' : links.last,
    );
  }

  factory TaskContext.fromJson(Map data) => TaskContext(
    course: data['course']?.toString() ?? '',
    informationStatus: InformationStatus.parse(data['informationStatus']),
    verifiedAt: DateTime.tryParse(data['verifiedAt']?.toString() ?? ''),
    sourceUrl: data['sourceUrl']?.toString() ?? '',
    sourceNote: data['sourceNote']?.toString() ?? '',
    progress: data['progress']?.toString() ?? '',
    nextStep: data['nextStep']?.toString() ?? '',
    resources: _strings(data['resources']),
    progressUpdatedAt: DateTime.tryParse(
      data['progressUpdatedAt']?.toString() ?? '',
    ),
    changes: _strings(data['changes']),
  );

  static List<String> _strings(dynamic value) => value is List
      ? value.whereType<String>().where((s) => s.trim().isNotEmpty).toList()
      : const [];

  Map<String, dynamic> toJson() => {
    'course': course,
    'informationStatus': informationStatus.name,
    'verifiedAt': verifiedAt?.toIso8601String(),
    'sourceUrl': sourceUrl,
    'sourceNote': sourceNote,
    'progress': progress,
    'nextStep': nextStep,
    'resources': resources,
    'progressUpdatedAt': progressUpdatedAt?.toIso8601String(),
    'changes': changes,
  };

  TaskContext copyWith({
    String? course,
    InformationStatus? informationStatus,
    DateTime? verifiedAt,
    bool clearVerifiedAt = false,
    String? sourceUrl,
    String? sourceNote,
    String? progress,
    String? nextStep,
    List<String>? resources,
    DateTime? progressUpdatedAt,
    List<String>? changes,
  }) => TaskContext(
    course: course ?? this.course,
    informationStatus: informationStatus ?? this.informationStatus,
    verifiedAt: clearVerifiedAt ? null : verifiedAt ?? this.verifiedAt,
    sourceUrl: sourceUrl ?? this.sourceUrl,
    sourceNote: sourceNote ?? this.sourceNote,
    progress: progress ?? this.progress,
    nextStep: nextStep ?? this.nextStep,
    resources: resources ?? this.resources,
    progressUpdatedAt: progressUpdatedAt ?? this.progressUpdatedAt,
    changes: changes ?? this.changes,
  );
}
