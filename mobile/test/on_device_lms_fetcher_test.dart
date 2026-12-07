import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:studysync_mobile/models/studysync_models.dart';
import 'package:studysync_mobile/services/on_device_lms_fetcher.dart';

void main() {
  const ikuConfig = UniversityConfig(
    universityId: 'iku_cats',
    universityName: 'İKÜ CATS',
    adapter: 'sakai',
    baseUrl: 'https://cats.iku.edu.tr',
    lookbackHours: 48,
    endpoints: <String, String>{
      'announcements': '/direct/announcement/user.json',
      'login': '/portal/login',
    },
  );

  test('OnDeviceLmsFetcher Sakai duyurularını son 48 saate göre çeker', () async {
    final now = DateTime.utc(2026, 12, 7, 12, 0);
    final recentMs = now.subtract(const Duration(hours: 3)).millisecondsSinceEpoch;
    final oldMs = now.subtract(const Duration(hours: 72)).millisecondsSinceEpoch;

    final fetcher = OnDeviceLmsFetcher(
      executor: (
        String method,
        Uri uri,
        Map<String, String> headers,
        String? body,
      ) async {
        expect(headers['Cookie'], 'JSESSIONID=valid');
        return HttpResponseData(
          statusCode: 200,
          body: jsonEncode(<String, dynamic>{
            'announcement_collection': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'a1',
                'title': 'Vize Hatırlatması',
                'body': 'Salı günü 10:00',
                'siteTitle': 'Diferansiyel Denklemler',
                'createdOn': recentMs,
              },
              <String, dynamic>{
                'id': 'a2',
                'title': 'Eski Duyuru',
                'body': 'Arşiv',
                'createdOn': oldMs,
              },
            ],
          }),
        );
      },
    );

    final snap = await fetcher.fetchRecent(
      config: ikuConfig,
      cookieHeader: 'JSESSIONID=valid',
      now: now,
    );
    expect(snap.announcements.length, 1);
    expect(snap.announcements.first.title, 'Vize Hatırlatması');
  });

  test('OnDeviceLmsFetcher 401 ve HTML login yanıtında LmsSessionExpiredException fırlatır', () async {
    final fetcher401 = OnDeviceLmsFetcher(
      executor: (String m, Uri u, Map<String, String> h, String? b) async {
        return const HttpResponseData(statusCode: 401, body: 'Unauthorized');
      },
    );

    await expectLater(
      fetcher401.fetchRecent(config: ikuConfig, cookieHeader: 'expired'),
      throwsA(isA<LmsSessionExpiredException>()),
    );

    final fetcherHtml = OnDeviceLmsFetcher(
      executor: (String m, Uri u, Map<String, String> h, String? b) async {
        return const HttpResponseData(
          statusCode: 200,
          body: '<html><form action="/portal/login"><input type="password"/></form></html>',
        );
      },
    );

    await expectLater(
      fetcherHtml.fetchRecent(config: ikuConfig, cookieHeader: 'expired'),
      throwsA(isA<LmsSessionExpiredException>()),
    );
  });
}
