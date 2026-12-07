enum SemanticRole {
  homeworkTask,
  confusedExplain,
  examImportant,
  formulaTheorem,
  normal,
}

enum SyncStatus {
  pending,
  running,
  completed,
  retryScheduled,
  authExpired,
  failed,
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
  });

  final String title;
  final String course;
  final DateTime dueAt;
  final String kind;
  final String? url;

  factory LmsDeadline.fromJson(Map<String, dynamic> json) {
    return LmsDeadline(
      title: json['title'] as String? ?? '',
      course: json['course'] as String? ?? '',
      dueAt: DateTime.tryParse(json['due_at'] as String? ?? '') ?? DateTime.now(),
      kind: json['kind'] as String? ?? 'other',
      url: json['url'] as String?,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'title': title,
        'course': course,
        'due_at': dueAt.toIso8601String(),
        'kind': kind,
        'url': url,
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

  factory StudyBundle.fromJson(Map<String, dynamic> json) {
    List<String> strList(String key) =>
        (json[key] as List<dynamic>? ?? const <dynamic>[])
            .map((dynamic e) => e.toString())
            .toList();

    final tokenUsage = json['token_usage'];
    final savings = tokenUsage is Map<String, dynamic>
        ? ((tokenUsage['diff_savings_percent'] as num?)?.toDouble() ?? 0.0)
        : ((json['diff_savings_percent'] as num?)?.toDouble() ?? 0.0);

    return StudyBundle(
      courseName: json['course_name'] as String? ?? 'Ders',
      generatedAt:
          DateTime.tryParse(json['generated_at'] as String? ?? '') ??
              DateTime.now(),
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
    this.rubricSteps = const <String>[],
  });

  final String questionId;
  final String topic;
  final String sourceTag;
  final int points;
  final String prompt;
  final String expectedAnswer;
  final List<String> rubricSteps;

  factory MockExamQuestion.fromJson(Map<String, dynamic> json) {
    return MockExamQuestion(
      questionId: json['question_id'] as String? ?? '',
      topic: json['topic'] as String? ?? '',
      sourceTag: json['source_tag'] as String? ?? 'exam_yellow',
      points: (json['points'] as num?)?.toInt() ?? 20,
      prompt: json['prompt'] as String? ?? '',
      expectedAnswer: json['expected_answer'] as String? ?? '',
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
        'rubric_steps': rubricSteps,
      };
}
