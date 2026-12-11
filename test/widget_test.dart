import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_flutter/main.dart';

void main() {
  testWidgets('StickerApp smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(const StickerApp());
    await tester.pump();
    expect(find.text('Beranda'), findsOneWidget);
    expect(find.text('Koleksi'), findsOneWidget);
    expect(find.text('Buat'), findsOneWidget);
    expect(find.text('Profil'), findsOneWidget);
  });
}
