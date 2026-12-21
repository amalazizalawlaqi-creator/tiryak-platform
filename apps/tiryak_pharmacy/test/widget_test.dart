import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tiryak_core/tiryak_core.dart';
import 'package:tiryak_pharmacy/main.dart';
import 'package:tiryak_pharmacy/state/pharmacy_state.dart';
import 'package:tiryak_pharmacy/screens/pos_tab.dart';

void main() {
  testWidgets('TiryakPharmacyApp renders standalone pharmacy login cleanly on narrow phone', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = TiryakApiClient();

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: api,
        child: const TiryakPharmacyApp(),
      ),
    );
    await tester.pump();

    expect(find.text('ترياق للصيدليات'), findsOneWidget);
    expect(find.text('دخول إلى نظام الصيدلية'), findsOneWidget);
    expect(find.text('دخول تجريبي مؤقت (حساب صيدلي للمعاينة)'), findsOneWidget);
    expect(find.text('صيدلي صنعاء'), findsNothing);
    expect(find.text('صيدلي عدن'), findsNothing);
  });

  testWidgets('PosTab renders split-screen desktop POS cleanly & adds medicine to receipt', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = TiryakApiClient();
    final state = PharmacyState(api);
    state.inventory = [
      {
        'medicine_id': 'med_panadol',
        'name_ar': 'بنادول أدفانس 500 ملغ',
        'name_en': 'Panadol Advance',
        'scientific_name': 'Paracetamol',
        'category': 'مسكنات وخافض حرارة',
        'unit_price': 1750,
        'discount_percent': 0,
        'stock_quantity': 20,
        'requires_cold_chain': false,
        'requires_prescription': false,
        'barcode': '6281000112',
      }
    ];
    state.loading = false;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: api),
          ChangeNotifierProvider.value(value: state),
        ],
        child: const MaterialApp(
          locale: Locale('ar', 'YE'),
          home: Scaffold(body: PosTab()),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('نقطة البيع والكاشير الذكي (POS)'), findsOneWidget);
    expect(find.text('بنادول أدفانس 500 ملغ'), findsOneWidget);

    await tester.tap(find.text('بنادول أدفانس 500 ملغ'));
    await tester.pump();

    expect(state.posCart.length, 1);
    expect(find.text('إصدار الفاتورة (1750 ر.ي)'), findsOneWidget);
  });
}
