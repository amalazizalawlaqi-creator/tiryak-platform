import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tiryak_core/tiryak_core.dart';
import 'package:tiryak_patient/main.dart';
import 'package:tiryak_patient/state/patient_state.dart';

void main() {
  testWidgets('TiryakPatientApp renders RTL Chefaa-style marketplace cleanly with zero overflow on narrow phone', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = TiryakApiClient();
    final state = PatientState(api);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: api),
          ChangeNotifierProvider.value(value: state),
        ],
        child: const TiryakPatientApp(),
      ),
    );
    await tester.pump();

    expect(find.text('الرئيسية'), findsOneWidget);
    expect(find.text('الأدوية والخريطة'), findsOneWidget);
    expect(find.text('طلباتي والوصفات'), findsOneWidget);
    expect(find.text('ملفي الصحي'), findsOneWidget);
    expect(find.text('اطلب بالروشتة'), findsOneWidget);
    expect(find.text('الاستشارات الطبية'), findsAtLeastNWidgets(1));
    expect(find.text('دليل التطبيق'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('ماذا تريد أن تفعل الآن؟'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('ماذا تريد أن تفعل الآن؟'), findsOneWidget);
  });
}
