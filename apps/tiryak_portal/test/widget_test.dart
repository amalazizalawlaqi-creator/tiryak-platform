import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tiryak_core/tiryak_core.dart';
import 'package:tiryak_portal/main.dart';

void main() {
  testWidgets('TiryakPortalApp renders Doctor & Admin portal login cleanly on narrow phone', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = TiryakApiClient();

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: api,
        child: const TiryakPortalApp(),
      ),
    );
    await tester.pump();

    expect(find.text('بوابة الطبيب والإدارة'), findsOneWidget);
    expect(find.text('دخول إلى البوابة'), findsOneWidget);
    expect(find.text('دخول تجريبي مؤقت (حساب طبيب للمعاينة)'), findsOneWidget);
    expect(find.text('الطبيب (د. سارة)'), findsNothing);
    expect(find.text('الأدمن (الرقابة)'), findsNothing);
  });
}
