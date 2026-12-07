// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studysync_mobile/main.dart';

void main() {
  testWidgets(
    'StudySyncApp Sokratik ipucu, Flashcard çevirme, sekmeler ve 401 yenileme bannerını doğrular',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        const StudySyncApp(initialAuthExpired: true),
      );
      await tester.pumpAndSettle();

      // Ana sayfada 401 Oturum Yenile bannerı görünmeli
      expect(find.byKey(const Key('renew-lms-btn')), findsOneWidget);
      expect(find.textContaining('401 Oturum Süresi Doldu'), findsOneWidget);

      // Çalışma Paketi sekmesine geç
      await tester.tap(find.text('Çalışma Paketi'));
      await tester.pumpAndSettle();

      // Sokratik İpucu 1 açılmadan önce hint metni gizli, görünür alana kaydırılıp tıklanınca görünür
      expect(find.textContaining('İntegral çarpanı yöntemini kullanın'), findsNothing);
      await tester.ensureVisible(find.byKey(const Key('hw-0-hint1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('hw-0-hint1')));
      await tester.pumpAndSettle();
      expect(find.textContaining('İntegral çarpanı yöntemini kullanın'), findsOneWidget);

      // Active Recall Flashcard'a kaydır ve çevir
      await tester.scrollUntilVisible(
        find.byKey(const Key('flashcard-0')),
        200.0,
      );
      await tester.ensureVisible(find.byKey(const Key('flashcard-0')));
      await tester.pumpAndSettle();
      expect(find.text('SORU'), findsOneWidget);
      await tester.tap(find.byKey(const Key('flashcard-0')));
      await tester.pumpAndSettle();
      expect(find.text('CEVAP'), findsOneWidget);
      expect(find.text('mu(x) = exp(integral P(x) dx)'), findsOneWidget);
      expect(find.textContaining('Denklem standart formda'), findsOneWidget);

      // LMS & Takvim sekmesine geç (taşma olmadan açılmalı)
      await tester.tap(find.text('LMS & Takvim'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Üniversite LMS Yapılandırması'), findsOneWidget);

      // Sınav Stüdyosu sekmesine geç
      await tester.tap(find.text('Sınav Stüdyosu'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Vize / Final Karma Deneme Sınavı'), findsOneWidget);
    },
  );
}
