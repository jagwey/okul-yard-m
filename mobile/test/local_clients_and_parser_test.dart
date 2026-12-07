import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:studysync_mobile/models/studysync_models.dart';
import 'package:studysync_mobile/services/direct_gemini_client.dart';
import 'package:studysync_mobile/services/direct_notebooklm_client.dart';
import 'package:studysync_mobile/services/google_oauth_token_manager.dart';
import 'package:studysync_mobile/services/local_bundle_parser.dart';
import 'package:studysync_mobile/services/local_math_verifier.dart';
import 'package:studysync_mobile/services/on_device_lms_fetcher.dart';
import 'package:studysync_mobile/services/secure_vault.dart';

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
    test('routes heavy notes to gemini-3.6-flash and parses response',
        () async {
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

      expect(
        capturedUri.toString(),
        contains('gemini-3.6-flash:generateContent'),
      );
      expect(bundle.courseName, 'Lineer Cebir');
      expect(bundle.feynmanSummary.first, 'Özdeğer özet cümlesi');
      expect(bundle.provider, contains('gemini-3.6-flash'));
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

    test(
        'sends x-goog-api-key header, filters thought parts, and falls back to gemini-3.5-flash on 429',
        () async {
      final calledUris = <Uri>[];
      final capturedHeaders = <Map<String, String>>[];
      final client = DirectGeminiClient(
        executor: (
          String method,
          Uri uri,
          Map<String, String> headers,
          String? body,
        ) async {
          calledUris.add(uri);
          capturedHeaders.add(headers);
          if (uri.toString().contains('gemini-3.6-flash')) {
            return const HttpResponseData(
              statusCode: 429,
              body: '{"error":"RESOURCE_EXHAUSTED"}',
            );
          }
          return HttpResponseData(
            statusCode: 200,
            body: jsonEncode(<String, dynamic>{
              'candidates': <Map<String, dynamic>>[
                <String, dynamic>{
                  'finishReason': 'STOP',
                  'content': <String, dynamic>{
                    'parts': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'thought': true,
                        'text': 'İç düşünme süreci...',
                      },
                      <String, dynamic>{
                        'text': jsonEncode(<String, dynamic>{
                          'feynman_summary': <String>['Flash yedek özeti'],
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
        apiKey: 'AIzaHeaderKey',
        notebook: nb,
        selectedPages: nb.pages,
      );

      expect(calledUris.length, 2);
      expect(
        calledUris.first.toString(),
        contains('gemini-3.6-flash:generateContent'),
      );
      expect(calledUris.first.toString(), isNot(contains('key=')));
      expect(
        calledUris.last.toString(),
        contains('gemini-3.5-flash:generateContent'),
      );
      expect(capturedHeaders.first['x-goog-api-key'], 'AIzaHeaderKey');
      expect(bundle.provider, 'gemini_api (gemini-3.5-flash)');
      expect(bundle.feynmanSummary, <String>['Flash yedek özeti']);
    });

    test('throws descriptive Turkish DirectGeminiException on SAFETY block',
        () async {
      final clientBlock = DirectGeminiClient(
        executor: (
          String method,
          Uri uri,
          Map<String, String> headers,
          String? body,
        ) async {
          return HttpResponseData(
            statusCode: 200,
            body: jsonEncode(<String, dynamic>{
              'promptFeedback': <String, dynamic>{'blockReason': 'SAFETY'},
              'candidates': <dynamic>[],
            }),
          );
        },
      );

      final nb = _sampleNotebook(heavy: false);
      await expectLater(
        () => clientBlock.synthesize(
          apiKey: 'AIzaTest',
          notebook: nb,
          selectedPages: nb.pages,
        ),
        throwsA(
          predicate<DirectGeminiException>(
            (DirectGeminiException e) => e.message.contains('SAFETY'),
          ),
        ),
      );

      final clientFinish = DirectGeminiClient(
        executor: (
          String method,
          Uri uri,
          Map<String, String> headers,
          String? body,
        ) async {
          return HttpResponseData(
            statusCode: 200,
            body: jsonEncode(<String, dynamic>{
              'candidates': <Map<String, dynamic>>[
                <String, dynamic>{'finishReason': 'SAFETY'},
              ],
            }),
          );
        },
      );

      await expectLater(
        () => clientFinish.synthesize(
          apiKey: 'AIzaTest',
          notebook: nb,
          selectedPages: nb.pages,
        ),
        throwsA(
          predicate<DirectGeminiException>(
            (DirectGeminiException e) => e.message.contains('SAFETY'),
          ),
        ),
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

    test('sends mime_type text/markdown, uses webUri, and retries once after 401 refresh',
        () async {
      var listAttempts = 0;
      Map<String, dynamic>? capturedSourcePayload;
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
            listAttempts++;
            if (headers['Authorization'] == 'Bearer ya29.expired') {
              return const HttpResponseData(
                statusCode: 401,
                body: 'UNAUTHENTICATED',
              );
            }
            return const HttpResponseData(
              statusCode: 200,
              body: '{"notebooks": [{"name": "notebooks/nb-77", "displayName": "Lineer Cebir", "webUri": "https://notebooklm.google.com/notebook/nb-77"}]}',
            );
          }
          if (method == 'POST' && path.endsWith('/sources')) {
            capturedSourcePayload =
                jsonDecode(body ?? '{}') as Map<String, dynamic>;
            return const HttpResponseData(
              statusCode: 200,
              body:
                  '{"name": "notebooks/nb-77/sources/src-9", "state": "ACTIVE"}',
            );
          }
          return const HttpResponseData(statusCode: 404, body: 'Not Found');
        },
      );

      final nb = _sampleNotebook();
      var refreshCalls = 0;
      final res = await client.pushNote(
        accessToken: 'ya29.expired',
        notebook: nb,
        selectedPages: nb.pages,
        onRefreshToken: () async {
          refreshCalls++;
          return 'ya29.fresh';
        },
      );

      expect(listAttempts, 2);
      expect(refreshCalls, 1);
      expect(capturedSourcePayload?['mime_type'], 'text/markdown');
      expect(res.notebookUrl, 'https://notebooklm.google.com/notebook/nb-77');
      expect(res.sourceState, 'ACTIVE');
    });
  });

  group('GoogleOAuthTokenManager', () {
    test('imports authorized_user JSON, stores project id, and refreshes tokens',
        () async {
      final vault = InMemorySecureVault();
      var now = DateTime.utc(2026, 12, 7, 12, 0);
      var tokenRequests = 0;
      String? lastBody;
      Map<String, String>? lastHeaders;

      final manager = GoogleOAuthTokenManager(
        vault: vault,
        nowFn: () => now,
        executor: (
          String method,
          Uri uri,
          Map<String, String> headers,
          String? body,
        ) async {
          tokenRequests++;
          lastHeaders = headers;
          lastBody = body;
          return HttpResponseData(
            statusCode: 200,
            body: jsonEncode(<String, dynamic>{
              'access_token': 'ya29.token_$tokenRequests',
              'expires_in': 3600,
            }),
          );
        },
      );

      final ok = await manager.importAuthorizedUserJson(
        jsonEncode(<String, dynamic>{
          'client_id': 'client-123.apps.googleusercontent.com',
          'client_secret': 'sec-456',
          'refresh_token': '1//refresh-789',
          'quota_project_id': 'studysync-proj',
        }),
      );

      expect(ok, isTrue);
      expect(tokenRequests, 1);
      expect(
        lastHeaders?['Content-Type'],
        'application/x-www-form-urlencoded',
      );
      expect(lastBody, contains('grant_type=refresh_token'));
      expect(lastBody, contains('client_id=client-123.apps.googleusercontent.com'));
      expect(await manager.hasRefreshCredentials(), isTrue);
      expect(await vault.getSecret('gemini_notebook_token'), 'ya29.token_1');
      expect(await vault.getSecret('google_drive_token'), 'ya29.token_1');
      expect(await vault.getSecret('gcp_project_id'), 'studysync-proj');

      // Cached token returned while expiry > 2 min in future
      now = now.add(const Duration(minutes: 30));
      final cached = await manager.getValidAccessToken(
        fallbackTokenKey: 'google_drive_token',
      );
      expect(cached, 'ya29.token_1');
      expect(tokenRequests, 1);

      // Refreshes automatically when within 2 minutes of expiry
      now = now.add(const Duration(minutes: 29));
      final refreshed = await manager.getValidAccessToken(
        fallbackTokenKey: 'google_drive_token',
      );
      expect(refreshed, 'ya29.token_2');
      expect(tokenRequests, 2);
      expect(await vault.getSecret('gemini_notebook_token'), 'ya29.token_2');
    });

    test('returns false on invalid JSON and throws GoogleOAuthException on HTTP 400',
        () async {
      final vault = InMemorySecureVault();
      final manager = GoogleOAuthTokenManager(
        vault: vault,
        executor: (
          String method,
          Uri uri,
          Map<String, String> headers,
          String? body,
        ) async {
          return const HttpResponseData(
            statusCode: 400,
            body: '{"error":"invalid_grant"}',
          );
        },
      );

      expect(await manager.importAuthorizedUserJson('not-json'), isFalse);
      expect(await manager.importAuthorizedUserJson('{"client_id":"only"}'), isFalse);

      await expectLater(
        () => manager.importAuthorizedUserJson(
          '{"client_id":"cid","refresh_token":"rtok"}',
        ),
        throwsA(isA<GoogleOAuthException>()),
      );
    });
  });

  group('defaultDartIoHttpExecutor', () {
    test('sends and receives UTF-8 Turkish JSON when Content-Type omits charset',
        () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var receivedBody = '';
      String? receivedTransferEncoding;
      int receivedContentLength = -1;
      server.listen((HttpRequest request) async {
        receivedTransferEncoding =
            request.headers.value(HttpHeaders.transferEncodingHeader);
        receivedContentLength = request.headers.contentLength;
        receivedBody = await const Utf8Decoder().bind(request).join();
        final replyBytes = utf8.encode(
          '{"ok":true,"echo":"Özet tamamlandı: ğŞıİöüç"}',
        );
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.set('Content-Type', 'application/json');
        request.response.add(replyBytes);
        await request.response.close();
      });

      try {
        const payload = '{"text":"Öğrenci çalışma özeti: ğŞıİöüç"}';
        final resp = await defaultDartIoHttpExecutor(
          'POST',
          Uri.parse('http://127.0.0.1:${server.port}/generate'),
          <String, String>{'Content-Type': 'application/json'},
          payload,
        );
        expect(receivedTransferEncoding, isNull);
        expect(receivedContentLength, utf8.encode(payload).length);
        expect(receivedBody, payload);
        expect(resp.statusCode, 200);
        expect(resp.body, contains('Özet tamamlandı: ğŞıİöüç'));
      } finally {
        await server.close(force: true);
      }
    });
  });
}
