enum SemanticRole {
  homeworkTask,
  confusedExplain,
  examImportant,
  formulaTheorem,
  normal;

  static SemanticRole fromWire(String? raw) {
    switch ((raw ?? '').toUpperCase()) {
      case 'HOMEWORK_TASK':
      case 'HOMEWORKTASK':
        return SemanticRole.homeworkTask;
      case 'CONFUSED_EXPLAIN':
      case 'CONFUSEDEXPLAIN':
        return SemanticRole.confusedExplain;
      case 'EXAM_IMPORTANT':
      case 'EXAMIMPORTANT':
        return SemanticRole.examImportant;
      case 'FORMULA_THEOREM':
      case 'FORMULATHEOREM':
        return SemanticRole.formulaTheorem;
      default:
        return SemanticRole.normal;
    }
  }

  String toWire() {
    switch (this) {
      case SemanticRole.homeworkTask:
        return 'HOMEWORK_TASK';
      case SemanticRole.confusedExplain:
        return 'CONFUSED_EXPLAIN';
      case SemanticRole.examImportant:
        return 'EXAM_IMPORTANT';
      case SemanticRole.formulaTheorem:
        return 'FORMULA_THEOREM';
      case SemanticRole.normal:
        return 'NORMAL';
    }
  }

  String get turkishLabel {
    switch (this) {
      case SemanticRole.homeworkTask:
        return 'Ödev';
      case SemanticRole.confusedExplain:
        return 'Anlaşılmayan';
      case SemanticRole.examImportant:
        return 'Sınavda Çıkar';
      case SemanticRole.formulaTheorem:
        return 'Formül';
      case SemanticRole.normal:
        return 'Normal';
    }
  }
}

enum SyncStatus {
  pending,
  running,
  completed,
  retryScheduled,
  authExpired,
  failed,
}

enum FlashcardMastery {
  newCard,
  learning,
  known;

  static FlashcardMastery fromName(String? raw) {
    return FlashcardMastery.values.firstWhere(
      (FlashcardMastery m) => m.name == raw,
      orElse: () => FlashcardMastery.newCard,
    );
  }
}

class BoundingBox {
  const BoundingBox({
    required this.minX,
    required this.minY,
    required this.maxX,
    required this.maxY,
  });

  final double minX;
  final double minY;
  final double maxX;
  final double maxY;

  factory BoundingBox.fromJson(Map<String, dynamic> json) {
    return BoundingBox(
      minX: (json['min_x'] as num?)?.toDouble() ?? 0.0,
      minY: (json['min_y'] as num?)?.toDouble() ?? 0.0,
      maxX: (json['max_x'] as num?)?.toDouble() ?? 0.0,
      maxY: (json['max_y'] as num?)?.toDouble() ?? 0.0,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'min_x': minX,
        'min_y': minY,
        'max_x': maxX,
        'max_y': maxY,
      };
}

class SemanticAnnotation {
  const SemanticAnnotation({
    required this.role,
    required this.colorArgb,
    required this.hueDeg,
    required this.saturation,
    required this.value,
    required this.bbox,
    this.strokeCount = 1,
    this.textHint,
    this.timestamp,
  });

  final SemanticRole role;
  final int colorArgb;
  final double hueDeg;
  final double saturation;
  final double value;
  final BoundingBox bbox;
  final int strokeCount;
  final String? textHint;
  final DateTime? timestamp;

  factory SemanticAnnotation.fromJson(Map<String, dynamic> json) {
    final rawBox = json['bbox'];
    return SemanticAnnotation(
      role: SemanticRole.fromWire(json['role'] as String?),
      colorArgb: (json['color_argb'] as num?)?.toInt() ?? 0,
      hueDeg: (json['hue_deg'] as num?)?.toDouble() ?? 0.0,
      saturation: (json['saturation'] as num?)?.toDouble() ?? 0.0,
      value: (json['value'] as num?)?.toDouble() ?? 0.0,
      bbox: rawBox is Map<String, dynamic>
          ? BoundingBox.fromJson(rawBox)
          : const BoundingBox(minX: 0, minY: 0, maxX: 0, maxY: 0),
      strokeCount: (json['stroke_count'] as num?)?.toInt() ?? 1,
      textHint: json['text_hint'] as String?,
      timestamp: json['timestamp'] is String
          ? DateTime.tryParse(json['timestamp'] as String)
          : null,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'role': role.toWire(),
        'color_argb': colorArgb,
        'hue_deg': hueDeg,
        'saturation': saturation,
        'value': value,
        'bbox': bbox.toJson(),
        'stroke_count': strokeCount,
        if (textHint != null) 'text_hint': textHint,
        if (timestamp != null) 'timestamp': timestamp!.toIso8601String(),
      };
}

class ParsedPage {
  const ParsedPage({
    required this.pageId,
    required this.pageIndex,
    this.lastUpdated,
    this.sessionDate,
    this.textContent = '',
    this.templateHash = '',
    this.annotations = const <SemanticAnnotation>[],
    this.imageBytesB64,
    this.contentHash = '',
  });

  final String pageId;
  final int pageIndex;
  final DateTime? lastUpdated;
  final String? sessionDate;
  final String textContent;
  final String templateHash;
  final List<SemanticAnnotation> annotations;
  final String? imageBytesB64;
  final String contentHash;

  factory ParsedPage.fromJson(Map<String, dynamic> json) {
    return ParsedPage(
      pageId: json['page_id'] as String? ?? 'p1',
      pageIndex: (json['page_index'] as num?)?.toInt() ?? 1,
      lastUpdated: json['last_updated'] is String
          ? DateTime.tryParse(json['last_updated'] as String)
          : null,
      sessionDate: json['session_date'] as String?,
      textContent: json['text_content'] as String? ?? '',
      templateHash: json['template_hash'] as String? ?? '',
      annotations: (json['annotations'] as List<dynamic>? ?? const <dynamic>[])
          .whereType<Map<String, dynamic>>()
          .map(SemanticAnnotation.fromJson)
          .toList(),
      imageBytesB64: json['image_bytes_b64'] as String?,
      contentHash: json['content_hash'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'page_id': pageId,
        'page_index': pageIndex,
        if (lastUpdated != null) 'last_updated': lastUpdated!.toIso8601String(),
        if (sessionDate != null) 'session_date': sessionDate,
        'text_content': textContent,
        'template_hash': templateHash,
        'annotations':
            annotations.map((SemanticAnnotation a) => a.toJson()).toList(),
        if (imageBytesB64 != null) 'image_bytes_b64': imageBytesB64,
        'content_hash': contentHash,
      };
}

class ParsedNotebook {
  const ParsedNotebook({
    required this.notebookId,
    required this.title,
    required this.sourcePath,
    required this.sourceFormat,
    this.courseName,
    this.pages = const <ParsedPage>[],
    this.parseWarnings = const <String>[],
  });

  final String notebookId;
  final String title;
  final String sourcePath;
  final String sourceFormat;
  final String? courseName;
  final List<ParsedPage> pages;
  final List<String> parseWarnings;

  String get effectiveCourseName =>
      (courseName != null && courseName!.trim().isNotEmpty)
          ? courseName!.trim()
          : title;

  int countRole(SemanticRole role) {
    var total = 0;
    for (final ParsedPage p in pages) {
      total += p.annotations
          .where((SemanticAnnotation a) => a.role == role)
          .length;
    }
    return total;
  }

  ParsedNotebook copyWith({
    String? title,
    String? courseName,
    List<ParsedPage>? pages,
    List<String>? parseWarnings,
  }) {
    return ParsedNotebook(
      notebookId: notebookId,
      title: title ?? this.title,
      sourcePath: sourcePath,
      sourceFormat: sourceFormat,
      courseName: courseName ?? this.courseName,
      pages: pages ?? this.pages,
      parseWarnings: parseWarnings ?? this.parseWarnings,
    );
  }

  factory ParsedNotebook.fromJson(Map<String, dynamic> json) {
    return ParsedNotebook(
      notebookId: json['notebook_id'] as String? ?? 'nb-1',
      title: json['title'] as String? ?? 'Ders Notu',
      sourcePath: json['source_path'] as String? ?? '',
      sourceFormat: json['source_format'] as String? ?? 'noteshelf',
      courseName: json['course_name'] as String?,
      pages: (json['pages'] as List<dynamic>? ?? const <dynamic>[])
          .whereType<Map<String, dynamic>>()
          .map(ParsedPage.fromJson)
          .toList(),
      parseWarnings:
          (json['parse_warnings'] as List<dynamic>? ?? const <dynamic>[])
              .map((dynamic e) => e.toString())
              .toList(),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'notebook_id': notebookId,
        'title': title,
        'source_path': sourcePath,
        'source_format': sourceFormat,
        if (courseName != null) 'course_name': courseName,
        'pages': pages.map((ParsedPage p) => p.toJson()).toList(),
        'parse_warnings': parseWarnings,
      };
}

class SavedNoteRecord {
  const SavedNoteRecord({
    required this.notebook,
    required this.updatedAt,
    this.notebookLmUrl,
    this.lastDiffSavingsPercent = 0.0,
    this.committedHashes = const <String, String>{},
  });

  final ParsedNotebook notebook;
  final DateTime updatedAt;
  final String? notebookLmUrl;
  final double lastDiffSavingsPercent;
  final Map<String, String> committedHashes;

  SavedNoteRecord copyWith({
    ParsedNotebook? notebook,
    DateTime? updatedAt,
    String? notebookLmUrl,
    double? lastDiffSavingsPercent,
    Map<String, String>? committedHashes,
  }) {
    return SavedNoteRecord(
      notebook: notebook ?? this.notebook,
      updatedAt: updatedAt ?? this.updatedAt,
      notebookLmUrl: notebookLmUrl ?? this.notebookLmUrl,
      lastDiffSavingsPercent:
          lastDiffSavingsPercent ?? this.lastDiffSavingsPercent,
      committedHashes: committedHashes ?? this.committedHashes,
    );
  }

  factory SavedNoteRecord.fromJson(Map<String, dynamic> json) {
    final rawHashes = json['committed_hashes'];
    final hashes = rawHashes is Map
        ? rawHashes.map((dynamic k, dynamic v) =>
            MapEntry<String, String>(k.toString(), v.toString()))
        : const <String, String>{};
    return SavedNoteRecord(
      notebook: ParsedNotebook.fromJson(
        json['notebook'] as Map<String, dynamic>? ?? const <String, dynamic>{},
      ),
      updatedAt: DateTime.tryParse(json['updated_at'] as String? ?? '') ??
          DateTime.now().toUtc(),
      notebookLmUrl: json['notebooklm_url'] as String?,
      lastDiffSavingsPercent:
          (json['last_diff_savings_percent'] as num?)?.toDouble() ?? 0.0,
      committedHashes: hashes,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'notebook': notebook.toJson(),
        'updated_at': updatedAt.toIso8601String(),
        if (notebookLmUrl != null) 'notebooklm_url': notebookLmUrl,
        'last_diff_savings_percent': lastDiffSavingsPercent,
        'committed_hashes': committedHashes,
      };
}

class LocalDiffResult {
  const LocalDiffResult({
    required this.changedPages,
    required this.contextPages,
    required this.selectedPages,
    required this.savingsPercent,
  });

  final List<ParsedPage> changedPages;
  final List<ParsedPage> contextPages;
  final List<ParsedPage> selectedPages;
  final double savingsPercent;
}

class VerificationResult {
  const VerificationResult({
    required this.expression,
    this.expected,
    required this.verified,
    required this.method,
    required this.detail,
  });

  final String expression;
  final String? expected;
  final bool verified;
  final String method;
  final String detail;

  factory VerificationResult.fromJson(Map<String, dynamic> json) {
    return VerificationResult(
      expression: json['expression'] as String? ?? '',
      expected: json['expected'] as String?,
      verified: json['verified'] as bool? ?? false,
      method: json['method'] as String? ?? 'unverified',
      detail: json['detail'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'expression': expression,
        'expected': expected,
        'verified': verified,
        'method': method,
        'detail': detail,
      };
}

class SocraticHomework {
  const SocraticHomework({
    required this.sourcePage,
    required this.problemSummary,
    required this.hint1Method,
    required this.hint2FirstStep,
    required this.fullSolutionLatex,
    this.verification,
  });

  final int sourcePage;
  final String problemSummary;
  final String hint1Method;
  final String hint2FirstStep;
  final String fullSolutionLatex;
  final VerificationResult? verification;

  factory SocraticHomework.fromJson(Map<String, dynamic> json) {
    final rawVer = json['verification'];
    return SocraticHomework(
      sourcePage: (json['source_page'] as num?)?.toInt() ?? 1,
      problemSummary: json['problem_summary'] as String? ?? '',
      hint1Method: json['hint_1_method'] as String? ?? '',
      hint2FirstStep: json['hint_2_first_step'] as String? ?? '',
      fullSolutionLatex: json['full_solution_latex'] as String? ?? '',
      verification: rawVer is Map<String, dynamic>
          ? VerificationResult.fromJson(rawVer)
          : null,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'source_page': sourcePage,
        'problem_summary': problemSummary,
        'hint_1_method': hint1Method,
        'hint_2_first_step': hint2FirstStep,
        'full_solution_latex': fullSolutionLatex,
        'verification': verification?.toJson(),
      };
}

class ActiveRecallCard {
  const ActiveRecallCard({
    required this.front,
    required this.back,
    this.tags = const <String>[],
    this.examTrapWarning,
  });

  final String front;
  final String back;
  final List<String> tags;
  final String? examTrapWarning;

  factory ActiveRecallCard.fromJson(Map<String, dynamic> json) {
    final rawTags = json['tags'] as List<dynamic>? ?? const <dynamic>[];
    return ActiveRecallCard(
      front: json['front'] as String? ?? '',
      back: json['back'] as String? ?? '',
      tags: rawTags.map((dynamic e) => e.toString()).toList(),
      examTrapWarning: json['exam_trap_warning'] as String?,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'front': front,
        'back': back,
        'tags': tags,
        'exam_trap_warning': examTrapWarning,
      };
}

class BoardErrorFlag {
  const BoardErrorFlag({
    required this.pageIndex,
    required this.studentWrote,
    required this.likelyIntended,
    required this.explanation,
  });

  final int pageIndex;
  final String studentWrote;
  final String likelyIntended;
  final String explanation;

  factory BoardErrorFlag.fromJson(Map<String, dynamic> json) {
    return BoardErrorFlag(
      pageIndex: (json['page_index'] as num?)?.toInt() ?? 1,
      studentWrote: json['student_wrote'] as String? ?? '',
      likelyIntended: json['likely_intended'] as String? ?? '',
      explanation: json['explanation'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'page_index': pageIndex,
        'student_wrote': studentWrote,
        'likely_intended': likelyIntended,
        'explanation': explanation,
      };
}

class LmsDeadline {
  const LmsDeadline({
    required this.title,
    this.course = '',
    required this.dueAt,
    this.kind = 'other',
    this.url,
    this.completed = false,
  });

  final String title;
  final String course;
  final DateTime dueAt;
  final String kind;
  final String? url;
  final bool completed;

  String get uniqueKey => '${course}_${title}_${dueAt.toIso8601String()}';

  LmsDeadline copyWith({bool? completed}) {
    return LmsDeadline(
      title: title,
      course: course,
      dueAt: dueAt,
      kind: kind,
      url: url,
      completed: completed ?? this.completed,
    );
  }

  factory LmsDeadline.fromJson(Map<String, dynamic> json) {
    return LmsDeadline(
      title: json['title'] as String? ?? '',
      course: json['course'] as String? ?? '',
      dueAt: DateTime.tryParse(json['due_at'] as String? ?? '') ?? DateTime.now(),
      kind: json['kind'] as String? ?? 'other',
      url: json['url'] as String?,
      completed: json['completed'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'title': title,
        'course': course,
        'due_at': dueAt.toIso8601String(),
        'kind': kind,
        'url': url,
        'completed': completed,
      };
}

class LmsAnnouncement {
  const LmsAnnouncement({
    required this.announcementId,
    required this.title,
    this.body = '',
    this.course = '',
    required this.publishedAt,
    this.url,
  });

  final String announcementId;
  final String title;
  final String body;
  final String course;
  final DateTime publishedAt;
  final String? url;

  factory LmsAnnouncement.fromJson(Map<String, dynamic> json) {
    return LmsAnnouncement(
      announcementId: json['announcement_id'] as String? ?? '',
      title: json['title'] as String? ?? 'Duyuru',
      body: json['body'] as String? ?? '',
      course: json['course'] as String? ?? '',
      publishedAt:
          DateTime.tryParse(json['published_at'] as String? ?? '') ??
              DateTime.now(),
      url: json['url'] as String?,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'announcement_id': announcementId,
        'title': title,
        'body': body,
        'course': course,
        'published_at': publishedAt.toIso8601String(),
        'url': url,
      };
}

class StudyBundle {
  const StudyBundle({
    this.id = '',
    this.noteId,
    this.provider = 'local',
    required this.courseName,
    required this.generatedAt,
    this.feynmanSummary = const <String>[],
    this.keyExamplesAndProofs = const <String>[],
    this.boardErrorFlags = const <BoardErrorFlag>[],
    this.socraticHomeworks = const <SocraticHomework>[],
    this.confusedExplanations = const <String>[],
    this.formulasAndTheorems = const <String>[],
    this.matchedPastQuestions = const <String>[],
    this.activeRecallCards = const <ActiveRecallCard>[],
    this.examTraps = const <String>[],
    this.lmsBriefing = const <String>[],
    this.deadlines = const <LmsDeadline>[],
    this.notebookLmUrl,
    this.diffSavingsPercent = 0.0,
  });

  final String id;
  final String? noteId;
  final String provider;
  final String courseName;
  final DateTime generatedAt;
  final List<String> feynmanSummary;
  final List<String> keyExamplesAndProofs;
  final List<BoardErrorFlag> boardErrorFlags;
  final List<SocraticHomework> socraticHomeworks;
  final List<String> confusedExplanations;
  final List<String> formulasAndTheorems;
  final List<String> matchedPastQuestions;
  final List<ActiveRecallCard> activeRecallCards;
  final List<String> examTraps;
  final List<String> lmsBriefing;
  final List<LmsDeadline> deadlines;
  final String? notebookLmUrl;
  final double diffSavingsPercent;

  String get effectiveId =>
      id.isNotEmpty ? id : '${courseName}_${generatedAt.millisecondsSinceEpoch}';

  StudyBundle copyWith({
    String? id,
    String? noteId,
    String? provider,
    String? notebookLmUrl,
    double? diffSavingsPercent,
    List<LmsDeadline>? deadlines,
  }) {
    return StudyBundle(
      id: id ?? this.id,
      noteId: noteId ?? this.noteId,
      provider: provider ?? this.provider,
      courseName: courseName,
      generatedAt: generatedAt,
      feynmanSummary: feynmanSummary,
      keyExamplesAndProofs: keyExamplesAndProofs,
      boardErrorFlags: boardErrorFlags,
      socraticHomeworks: socraticHomeworks,
      confusedExplanations: confusedExplanations,
      formulasAndTheorems: formulasAndTheorems,
      matchedPastQuestions: matchedPastQuestions,
      activeRecallCards: activeRecallCards,
      examTraps: examTraps,
      lmsBriefing: lmsBriefing,
      deadlines: deadlines ?? this.deadlines,
      notebookLmUrl: notebookLmUrl ?? this.notebookLmUrl,
      diffSavingsPercent: diffSavingsPercent ?? this.diffSavingsPercent,
    );
  }

  factory StudyBundle.fromJson(Map<String, dynamic> json) {
    List<String> strList(String key) =>
        (json[key] as List<dynamic>? ?? const <dynamic>[])
            .map((dynamic e) => e.toString())
            .toList();

    final tokenUsage = json['token_usage'];
    final savings = tokenUsage is Map<String, dynamic>
        ? ((tokenUsage['diff_savings_percent'] as num?)?.toDouble() ?? 0.0)
        : ((json['diff_savings_percent'] as num?)?.toDouble() ?? 0.0);

    final providerVal = tokenUsage is Map<String, dynamic>
        ? (tokenUsage['provider'] as String? ?? 'local')
        : (json['provider'] as String? ?? 'local');

    return StudyBundle(
      id: json['id'] as String? ?? '',
      noteId: json['note_id'] as String?,
      provider: providerVal,
      courseName: json['course_name'] as String? ?? 'Ders',
      generatedAt:
          DateTime.tryParse(json['generated_at'] as String? ?? '') ??
              DateTime.now().toUtc(),
      feynmanSummary: strList('feynman_summary'),
      keyExamplesAndProofs: strList('key_examples_and_proofs'),
      boardErrorFlags: (json['board_error_flags'] as List<dynamic>? ??
              const <dynamic>[])
          .whereType<Map<String, dynamic>>()
          .map(BoardErrorFlag.fromJson)
          .toList(),
      socraticHomeworks: (json['socratic_homeworks'] as List<dynamic>? ??
              const <dynamic>[])
          .whereType<Map<String, dynamic>>()
          .map(SocraticHomework.fromJson)
          .toList(),
      confusedExplanations: strList('confused_explanations'),
      formulasAndTheorems: strList('formulas_and_theorems'),
      matchedPastQuestions: strList('matched_past_questions'),
      activeRecallCards: (json['active_recall_cards'] as List<dynamic>? ??
              const <dynamic>[])
          .whereType<Map<String, dynamic>>()
          .map(ActiveRecallCard.fromJson)
          .toList(),
      examTraps: strList('exam_traps'),
      lmsBriefing: strList('lms_briefing'),
      deadlines: (json['deadlines'] as List<dynamic>? ?? const <dynamic>[])
          .whereType<Map<String, dynamic>>()
          .map(LmsDeadline.fromJson)
          .toList(),
      notebookLmUrl: json['notebooklm_url'] as String?,
      diffSavingsPercent: savings,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': effectiveId,
        if (noteId != null) 'note_id': noteId,
        'provider': provider,
        'course_name': courseName,
        'generated_at': generatedAt.toIso8601String(),
        'feynman_summary': feynmanSummary,
        'key_examples_and_proofs': keyExamplesAndProofs,
        'board_error_flags':
            boardErrorFlags.map((BoardErrorFlag e) => e.toJson()).toList(),
        'socratic_homeworks':
            socraticHomeworks.map((SocraticHomework e) => e.toJson()).toList(),
        'confused_explanations': confusedExplanations,
        'formulas_and_theorems': formulasAndTheorems,
        'matched_past_questions': matchedPastQuestions,
        'active_recall_cards':
            activeRecallCards.map((ActiveRecallCard e) => e.toJson()).toList(),
        'exam_traps': examTraps,
        'lms_briefing': lmsBriefing,
        'deadlines': deadlines.map((LmsDeadline e) => e.toJson()).toList(),
        'notebooklm_url': notebookLmUrl,
        'diff_savings_percent': diffSavingsPercent,
      };
}

class UniversityConfig {
  const UniversityConfig({
    required this.universityId,
    required this.universityName,
    required this.adapter,
    required this.baseUrl,
    this.authMode = 'webview_cookie',
    this.lookbackHours = 48,
    this.endpoints = const <String, String>{},
    this.selectors = const <String, String>{},
  });

  final String universityId;
  final String universityName;
  final String adapter;
  final String baseUrl;
  final String authMode;
  final int lookbackHours;
  final Map<String, String> endpoints;
  final Map<String, String> selectors;

  String get loginUrl {
    final loginPath = endpoints['login'] ?? '/login';
    if (loginPath.startsWith('http://') || loginPath.startsWith('https://')) {
      return loginPath;
    }
    final cleanBase = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final cleanPath = loginPath.startsWith('/') ? loginPath : '/$loginPath';
    return '$cleanBase$cleanPath';
  }

  factory UniversityConfig.fromJson(Map<String, dynamic> json) {
    Map<String, String> mapStr(String key) {
      final raw = json[key];
      if (raw is Map) {
        return raw.map((dynamic k, dynamic v) =>
            MapEntry<String, String>(k.toString(), v.toString()));
      }
      return const <String, String>{};
    }

    return UniversityConfig(
      universityId: json['university_id'] as String? ?? '',
      universityName: json['university_name'] as String? ?? '',
      adapter: json['adapter'] as String? ?? 'generic',
      baseUrl: json['base_url'] as String? ?? '',
      authMode: json['auth_mode'] as String? ?? 'webview_cookie',
      lookbackHours: (json['lookback_hours'] as num?)?.toInt() ?? 48,
      endpoints: mapStr('endpoints'),
      selectors: mapStr('selectors'),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'university_id': universityId,
        'university_name': universityName,
        'adapter': adapter,
        'base_url': baseUrl,
        'auth_mode': authMode,
        'lookback_hours': lookbackHours,
        'endpoints': endpoints,
        'selectors': selectors,
      };
}

class SyncQueueItem {
  const SyncQueueItem({
    required this.id,
    required this.filePath,
    required this.courseName,
    required this.status,
    required this.attemptCount,
    required this.nextAttemptAt,
    this.lastError,
  });

  final String id;
  final String filePath;
  final String courseName;
  final SyncStatus status;
  final int attemptCount;
  final DateTime nextAttemptAt;
  final String? lastError;

  SyncQueueItem copyWith({
    SyncStatus? status,
    int? attemptCount,
    DateTime? nextAttemptAt,
    String? lastError,
  }) {
    return SyncQueueItem(
      id: id,
      filePath: filePath,
      courseName: courseName,
      status: status ?? this.status,
      attemptCount: attemptCount ?? this.attemptCount,
      nextAttemptAt: nextAttemptAt ?? this.nextAttemptAt,
      lastError: lastError ?? this.lastError,
    );
  }

  factory SyncQueueItem.fromJson(Map<String, dynamic> json) {
    final statusName = json['status'] as String? ?? SyncStatus.pending.name;
    final parsedStatus = SyncStatus.values.firstWhere(
      (SyncStatus s) => s.name == statusName,
      orElse: () => SyncStatus.pending,
    );
    return SyncQueueItem(
      id: json['id'] as String? ?? '',
      filePath: json['file_path'] as String? ?? '',
      courseName: json['course_name'] as String? ?? '',
      status: parsedStatus,
      attemptCount: (json['attempt_count'] as num?)?.toInt() ?? 0,
      nextAttemptAt:
          DateTime.tryParse(json['next_attempt_at'] as String? ?? '') ??
              DateTime.now(),
      lastError: json['last_error'] as String?,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'file_path': filePath,
        'course_name': courseName,
        'status': status.name,
        'attempt_count': attemptCount,
        'next_attempt_at': nextAttemptAt.toIso8601String(),
        'last_error': lastError,
      };
}

class MockExamQuestion {
  const MockExamQuestion({
    required this.questionId,
    required this.topic,
    required this.sourceTag,
    required this.points,
    required this.prompt,
    required this.expectedAnswer,
    this.verificationLhs,
    this.verificationRhs,
    this.rubricSteps = const <String>[],
  });

  final String questionId;
  final String topic;
  final String sourceTag;
  final int points;
  final String prompt;
  final String expectedAnswer;
  final String? verificationLhs;
  final String? verificationRhs;
  final List<String> rubricSteps;

  factory MockExamQuestion.fromJson(Map<String, dynamic> json) {
    return MockExamQuestion(
      questionId: json['question_id'] as String? ?? '',
      topic: json['topic'] as String? ?? '',
      sourceTag: json['source_tag'] as String? ?? 'exam_yellow',
      points: (json['points'] as num?)?.toInt() ?? 20,
      prompt: json['prompt'] as String? ?? '',
      expectedAnswer: json['expected_answer'] as String? ?? '',
      verificationLhs: json['verification_lhs'] as String?,
      verificationRhs: json['verification_rhs'] as String?,
      rubricSteps: (json['rubric_steps'] as List<dynamic>? ?? const <dynamic>[])
          .map((dynamic e) => e.toString())
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'question_id': questionId,
        'topic': topic,
        'source_tag': sourceTag,
        'points': points,
        'prompt': prompt,
        'expected_answer': expectedAnswer,
        if (verificationLhs != null) 'verification_lhs': verificationLhs,
        if (verificationRhs != null) 'verification_rhs': verificationRhs,
        'rubric_steps': rubricSteps,
      };
}

class ExamResultRecord {
  const ExamResultRecord({
    required this.courseName,
    required this.earnedPoints,
    required this.totalPoints,
    required this.categorySummary,
    required this.takenAt,
  });

  final String courseName;
  final int earnedPoints;
  final int totalPoints;
  final String categorySummary;
  final DateTime takenAt;

  factory ExamResultRecord.fromJson(Map<String, dynamic> json) {
    return ExamResultRecord(
      courseName: json['course_name'] as String? ?? '',
      earnedPoints: (json['earned_points'] as num?)?.toInt() ?? 0,
      totalPoints: (json['total_points'] as num?)?.toInt() ?? 100,
      categorySummary: json['category_summary'] as String? ?? '',
      takenAt: DateTime.tryParse(json['taken_at'] as String? ?? '') ??
          DateTime.now().toUtc(),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'course_name': courseName,
        'earned_points': earnedPoints,
        'total_points': totalPoints,
        'category_summary': categorySummary,
        'taken_at': takenAt.toIso8601String(),
      };
}

class AppSettings {
  const AppSettings({
    this.universityId = 'iku_cats',
    this.aiMode = 'gemini_api',
    this.themePreference = 'paper',
    this.safFolderUri,
    this.companionServerUrl = '',
    this.onboardingCompleted = false,
  });

  final String universityId;
  final String aiMode; // 'gemini_api' | 'notebooklm' | 'student_pack' | 'companion'
  final String themePreference; // 'paper' | 'dark' | 'system'
  final String? safFolderUri;
  final String companionServerUrl;
  final bool onboardingCompleted;

  AppSettings copyWith({
    String? universityId,
    String? aiMode,
    String? themePreference,
    String? safFolderUri,
    bool clearSafFolder = false,
    String? companionServerUrl,
    bool? onboardingCompleted,
  }) {
    return AppSettings(
      universityId: universityId ?? this.universityId,
      aiMode: aiMode ?? this.aiMode,
      themePreference: themePreference ?? this.themePreference,
      safFolderUri: clearSafFolder ? null : (safFolderUri ?? this.safFolderUri),
      companionServerUrl: companionServerUrl ?? this.companionServerUrl,
      onboardingCompleted: onboardingCompleted ?? this.onboardingCompleted,
    );
  }

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    return AppSettings(
      universityId: json['university_id'] as String? ?? 'iku_cats',
      aiMode: json['ai_mode'] as String? ?? 'gemini_api',
      themePreference: json['theme_preference'] as String? ?? 'paper',
      safFolderUri: json['saf_folder_uri'] as String?,
      companionServerUrl: json['companion_server_url'] as String? ?? '',
      onboardingCompleted: json['onboarding_completed'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'university_id': universityId,
        'ai_mode': aiMode,
        'theme_preference': themePreference,
        if (safFolderUri != null) 'saf_folder_uri': safFolderUri,
        'companion_server_url': companionServerUrl,
        'onboarding_completed': onboardingCompleted,
      };
}

enum AutomationSource {
  safFolder,
  googleDrive;

  static AutomationSource fromName(String? raw) {
    return AutomationSource.values.firstWhere(
      (AutomationSource s) => s.name == raw,
      orElse: () => AutomationSource.safFolder,
    );
  }

  String get turkishLabel {
    switch (this) {
      case AutomationSource.safFolder:
        return 'Cihaz Klasörü (SAF)';
      case AutomationSource.googleDrive:
        return 'Google Drive (GoodNotes)';
    }
  }
}

enum AutomationAction {
  importOnly,
  importAndGemini,
  importAndNotebookLm;

  static AutomationAction fromName(String? raw) {
    return AutomationAction.values.firstWhere(
      (AutomationAction a) => a.name == raw,
      orElse: () => AutomationAction.importOnly,
    );
  }

  String get turkishLabel {
    switch (this) {
      case AutomationAction.importOnly:
        return 'Sadece İçe Aktar';
      case AutomationAction.importAndGemini:
        return 'İçe Aktar + Gemini Özetle';
      case AutomationAction.importAndNotebookLm:
        return 'İçe Aktar + NotebookLM';
    }
  }
}

String normalizeTurkishForMatch(String input) {
  final buf = StringBuffer();
  for (final int rune in input.runes) {
    switch (rune) {
      case 0x0130: // İ
      case 0x0131: // ı
      case 0x0049: // I
      case 0x0069: // i
        buf.write('i');
      case 0x00D6: // Ö
      case 0x00F6: // ö
        buf.write('o');
      case 0x00DC: // Ü
      case 0x00FC: // ü
        buf.write('u');
      case 0x00C7: // Ç
      case 0x00E7: // ç
        buf.write('c');
      case 0x015E: // Ş
      case 0x015F: // ş
        buf.write('s');
      case 0x011E: // Ğ
      case 0x011F: // ğ
        buf.write('g');
      default:
        buf.write(String.fromCharCode(rune).toLowerCase());
    }
  }
  return buf.toString();
}

class NoteAutomationRule {
  const NoteAutomationRule({
    required this.id,
    required this.name,
    this.keywordFilter = '',
    this.source = AutomationSource.safFolder,
    this.driveFolderName = 'GoodNotes',
    this.hour = 21,
    this.minute = 0,
    this.weekdays = const <int>[1, 2, 3, 4, 5, 6, 7],
    this.action = AutomationAction.importOnly,
    this.enabled = true,
    this.lastRunAt,
    this.lastRunSummary,
    this.importedCount = 0,
  });

  final String id;
  final String name;
  final String keywordFilter;
  final AutomationSource source;
  final String driveFolderName;
  final int hour;
  final int minute;
  final List<int> weekdays; // 1=Pazartesi .. 7=Pazar
  final AutomationAction action;
  final bool enabled;
  final DateTime? lastRunAt;
  final String? lastRunSummary;
  final int importedCount;

  bool matchesPath(String pathOrName) {
    final rawFilter = keywordFilter.trim();
    if (rawFilter.isEmpty) return true;
    final normTarget = normalizeTurkishForMatch(pathOrName);
    final groups = rawFilter
        .split(RegExp(r'[,;|]'))
        .map((String s) => s.trim())
        .where((String s) => s.isNotEmpty)
        .toList();
    if (groups.isEmpty) return true;

    final validGroups = <List<String>>[];
    for (final String group in groups) {
      final allWords = group
          .split(RegExp(r'\s+'))
          .map(normalizeTurkishForMatch)
          .where((String w) => w.isNotEmpty)
          .toList();
      if (allWords.isEmpty) continue;
      final longWords = allWords.where((String w) => w.length >= 2).toList();
      validGroups.add(longWords.isNotEmpty ? longWords : allWords);
    }
    if (validGroups.isEmpty) return true;

    return validGroups.any(
      (List<String> words) => words.every((String w) => normTarget.contains(w)),
    );
  }

  String get timeLabel {
    final hh = hour.toString().padLeft(2, '0');
    final mm = minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  String get scheduleLabel {
    final sorted = weekdays.toSet().toList()..sort();
    if (sorted.length == 7) {
      return 'Her gün $timeLabel';
    }
    if (sorted.length == 5 &&
        sorted.first == 1 &&
        sorted.last == 5) {
      return 'Hafta içi $timeLabel';
    }
    if (sorted.length == 2 && sorted.contains(6) && sorted.contains(7)) {
      return 'Hafta sonu $timeLabel';
    }
    const dayNames = <int, String>{
      1: 'Pzt',
      2: 'Sal',
      3: 'Çar',
      4: 'Per',
      5: 'Cum',
      6: 'Cmt',
      7: 'Paz',
    };
    final daysStr = sorted
        .map((int d) => dayNames[d] ?? '')
        .where((String s) => s.isNotEmpty)
        .join(', ');
    return daysStr.isEmpty ? 'Her gün $timeLabel' : '$daysStr · $timeLabel';
  }

  NoteAutomationRule copyWith({
    String? name,
    String? keywordFilter,
    AutomationSource? source,
    String? driveFolderName,
    int? hour,
    int? minute,
    List<int>? weekdays,
    AutomationAction? action,
    bool? enabled,
    DateTime? lastRunAt,
    String? lastRunSummary,
    int? importedCount,
  }) {
    return NoteAutomationRule(
      id: id,
      name: name ?? this.name,
      keywordFilter: keywordFilter ?? this.keywordFilter,
      source: source ?? this.source,
      driveFolderName: driveFolderName ?? this.driveFolderName,
      hour: hour ?? this.hour,
      minute: minute ?? this.minute,
      weekdays: weekdays ?? this.weekdays,
      action: action ?? this.action,
      enabled: enabled ?? this.enabled,
      lastRunAt: lastRunAt ?? this.lastRunAt,
      lastRunSummary: lastRunSummary ?? this.lastRunSummary,
      importedCount: importedCount ?? this.importedCount,
    );
  }

  factory NoteAutomationRule.fromJson(Map<String, dynamic> json) {
    final rawDays = (json['weekdays'] as List<dynamic>? ?? const <dynamic>[])
        .map((dynamic e) => (e as num?)?.toInt())
        .whereType<int>()
        .where((int d) => d >= 1 && d <= 7)
        .toList();
    return NoteAutomationRule(
      id: json['id'] as String? ?? 'auto-1',
      name: json['name'] as String? ?? 'Otomatik Not',
      keywordFilter: json['keyword_filter'] as String? ?? '',
      source: AutomationSource.fromName(json['source'] as String?),
      driveFolderName: json['drive_folder_name'] as String? ?? 'GoodNotes',
      hour: ((json['hour'] as num?)?.toInt() ?? 21).clamp(0, 23),
      minute: ((json['minute'] as num?)?.toInt() ?? 0).clamp(0, 59),
      weekdays: rawDays.isEmpty ? const <int>[1, 2, 3, 4, 5, 6, 7] : rawDays,
      action: AutomationAction.fromName(json['action'] as String?),
      enabled: json['enabled'] as bool? ?? true,
      lastRunAt: json['last_run_at'] is String
          ? DateTime.tryParse(json['last_run_at'] as String)
          : null,
      lastRunSummary: json['last_run_summary'] as String?,
      importedCount: (json['imported_count'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'keyword_filter': keywordFilter,
        'source': source.name,
        'drive_folder_name': driveFolderName,
        'hour': hour,
        'minute': minute,
        'weekdays': weekdays,
        'action': action.name,
        'enabled': enabled,
        if (lastRunAt != null) 'last_run_at': lastRunAt!.toIso8601String(),
        if (lastRunSummary != null) 'last_run_summary': lastRunSummary,
        'imported_count': importedCount,
      };
}

