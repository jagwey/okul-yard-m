import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:studysync_mobile/models/studysync_models.dart';
import 'package:studysync_mobile/services/direct_gemini_client.dart';
import 'package:studysync_mobile/services/direct_notebooklm_client.dart';
import 'package:studysync_mobile/services/local_bundle_parser.dart';
import 'package:studysync_mobile/services/local_math_verifier.dart';
import 'package:studysync_mobile/services/on_device_lms_fetcher.dart';

ParsedNotebook _sampleNotebook({bool heavy = true}) {
  return ParsedNotebook(
    notebookId: 'nb-1',
    title: 'Lineer Cebir',
    sourcePath: '/sdcard/lineer.nsa',
    sourceFormat: 'noteshelf',
    courseName: 'Lineer Cebir',
    pages: <ParsedPage>[
      ParsedPage(
        pageId: 'p1',
        pageIndex: 1,
        sessionDate: '2026-12-07',
        textContent: 'Özdeğerler ve karakteristik polinom.',
        contentHash: 'abc123',
        annotations: heavy
            ? const <SemanticAnnotation>[
                SemanticAnnotation(
                  role: SemanticRole.homeworkTask,
                  colorArgb: 0xFF00CC44,
                  hueDeg: 140,
                  saturation: 0.85,
                  value: 0.8,
                  bbox: BoundingBox(minX: 0, minY: 0, maxX: 50, maxY: 20),
                  textHint: 'det(A - lambda*I) = 0',
                ),
              ]
            : const <SemanticAnnotation>[],
      ),
    ],
  );
}

void main() {
  group('LocalMathVerifier', () {
    test('verifies algebraic and trigonometric identities numerically', () {
      final poly = LocalMathVerifier.verifyEquivalence(
        '(x - 1) * (x + 1)',
        'x^2 - 1',
      );
      expect(poly.verified, isTrue);

      final trig = LocalMathVerifier.verifyEquivalence(
        'sin(x)^2 + cos(x)^2',
        '1',
      );
      expect(trig.verified, isTrue);

      final scalar = LocalMathVerifier.verifyEquivalence('2 + 3 * 4', '14');
      expect(scalar.verified, isTrue);
    });

    test('rejects mismatched expressions and empty strings', () {
      final wrong = LocalMathVerifier.verifyEquivalence('x^2 + 1', 'x^2 - 1');
      expect(wrong.verified, isFalse);

      final empty = LocalMathVerifier.verifyEquivalence('', 'x');
      expect(empty.verified, isFalse);
    });
  });

  group('LocalBundleParser', () {
    test('parses fenced JSON and runs LocalMathVerifier on homeworks', () {
      const fenced = '''
Harika notlar! İşte JSON özeti:
```json
{
  "feynman_summary": ["Cümle 1.", "Cümle 2.", "Cümle 3."],
  "socratic_homeworks": [
    {
      "source_page": 2,
      "problem_summary": "x^2 - 1 çarpanlarına ayırın",
      "hint_1_method": "İki kare farkı kullanın",
      "hint_2_first_step": "(x-1) terimini yazın",
      "full_solution_latex": "(x-1)(x+1)",
      "verification_check": {"lhs": "(x-1)*(x+1)", "rhs": "x^2 - 1", "variable": "x"}
    }
  ],
  "formulas_and_theorems": ["\\\\frac{a}{b}"],
  "active_recall_cards": [
    {"front": "İki kare farkı?", "back": "(a-b)(a+b)", "tags": ["cebir"]}
  ]
}
```
''';
      final bundle = LocalBundleParser.parseBundleFromText(
        fenced,
        courseName: 'Matematik',
        noteId: 'nb-math',
      );

      expect(bundle.feynmanSummary.length, 3);
      expect(bundle.socraticHomeworks.length, 1);
      expect(bundle.socraticHomeworks.first.verification?.verified, isTrue);
      expect(bundle.activeRecallCards.length, 1);

      final podcast = LocalBundleParser.buildPodcastScript(bundle);
      expect(podcast, contains('a bölü b'));
      final tsv = LocalBundleParser.formatAnkiTsv(bundle.activeRecallCards);
      expect(tsv, contains('#separator:tab'));
      expect(tsv, contains('İki kare farkı?'));
      final md = LocalBundleParser.formatStudyMarkdown(bundle);
      expect(md, contains('# Matematik — StudySync Özeti'));
    });

    test('falls back cleanly when user pastes Turkish Markdown instead of JSON',
        () {
      const md = '''
## Özet
Özdeğerler bir matrisin ölçekleme katsayılarıdır.
Vektörün doğrultusu değişmez.

## Formüller
det(A - lambda I) = 0

## Sınav Tuzakları
İz ve determinant kontrolü yapmayı unutma.
''';
      final bundle = LocalBundleParser.parseBundleFromText(
        md,
        courseName: 'Lineer Cebir',
      );

      expect(bundle.feynmanSummary.isNotEmpty, isTrue);
      expect(bundle.formulasAndTheorems, isNotEmpty);
      expect(bundle.examTraps, isNotEmpty);
    });
  });

  group('DirectGeminiClient', () {
    test('routes heavy notes to gemini-2.5-pro and parses response', () async {
      Uri? capturedUri;
      final client = DirectGeminiClient(
        executor: (
          String method,
          Uri uri,
          Map<String, String> headers,
          String? body,
        ) async {
          capturedUri = uri;
          return HttpResponseData(
            statusCode: 200,
            body: jsonEncode(<String, dynamic>{
              'candidates': <Map<String, dynamic>>[
                <String, dynamic>{
                  'content': <String, dynamic>{
                    'parts': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'text': jsonEncode(<String, dynamic>{
                          'feynman_summary': <String>['Özdeğer özet cümlesi'],
                          'formulas_and_theorems': <String>['Av = lambda v'],
                        }),
                      },
                    ],
                  },
                },
              ],
            }),
          );
        },
      );

      final nb = _sampleNotebook(heavy: true);
      final bundle = await client.synthesize(
        apiKey: 'AIzaTestKey123',
        notebook: nb,
        selectedPages: nb.pages,
      );

      expect(capturedUri.toString(), contains('gemini-2.5-pro:generateContent'));
      expect(bundle.courseName, 'Lineer Cebir');
      expect(bundle.feynmanSummary.first, 'Özdeğer özet cümlesi');
      expect(bundle.provider, contains('gemini-2.5-pro'));
    });

    test('throws DirectGeminiException when API key is missing', () async {
      final client = DirectGeminiClient();
      final nb = _sampleNotebook(heavy: false);
      expect(
        () => client.synthesize(
          apiKey: '',
          notebook: nb,
          selectedPages: nb.pages,
        ),
        throwsA(isA<DirectGeminiException>()),
      );
    });
  });

  group('DirectNotebookLmClient', () {
    test('creates notebook, uploads source, polls ACTIVE, and returns URL',
        () async {
      var pollCount = 0;
      final client = DirectNotebookLmClient(
        sleepFn: (_) async {},
        executor: (
          String method,
          Uri uri,
          Map<String, String> headers,
          String? body,
        ) async {
          final path = uri.path;
          if (method == 'GET' && path.endsWith('/v1/notebooks')) {
            return const HttpResponseData(
              statusCode: 200,
              body: '{"notebooks": []}',
            );
          }
          if (method == 'POST' && path.endsWith('/v1/notebooks')) {
            return const HttpResponseData(
              statusCode: 200,
              body: '{"name": "notebooks/nb-99", "displayName": "Lineer Cebir"}',
            );
          }
          if (method == 'POST' && path.endsWith('/sources')) {
            return const HttpResponseData(
              statusCode: 200,
              body:
                  '{"name": "notebooks/nb-99/sources/src-1", "state": "PROCESSING"}',
            );
          }
          if (method == 'GET' && path.endsWith('/sources/src-1')) {
            pollCount++;
            return const HttpResponseData(
              statusCode: 200,
              body:
                  '{"name": "notebooks/nb-99/sources/src-1", "state": "ACTIVE"}',
            );
          }
          return const HttpResponseData(statusCode: 404, body: 'Not Found');
        },
      );

      final nb = _sampleNotebook();
      final res = await client.pushNote(
        accessToken: 'ya29.testtoken',
        notebook: nb,
        selectedPages: nb.pages,
      );

      expect(res.notebookId, 'nb-99');
      expect(res.notebookUrl, 'https://notebook.google/notebook/nb-99');
      expect(res.sourceState, 'ACTIVE');
      expect(pollCount, 1);
    });

    test('translates WORKSPACE_ACCOUNT_NOT_SUPPORTED cleanly', () async {
      final client = DirectNotebookLmClient(
        executor: (
          String method,
          Uri uri,
          Map<String, String> headers,
          String? body,
        ) async {
          return const HttpResponseData(
            statusCode: 403,
            body: 'WORKSPACE_ACCOUNT_NOT_SUPPORTED',
          );
        },
      );

      final nb = _sampleNotebook();
      await expectLater(
        () => client.pushNote(
          accessToken: 'ya29.school',
          notebook: nb,
          selectedPages: nb.pages,
        ),
        throwsA(
          predicate<NotebookLmException>(
            (NotebookLmException e) => e.message.contains('@gmail.com'),
          ),
        ),
      );
    });
  });
}
