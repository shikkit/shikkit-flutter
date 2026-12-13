import 'package:flutter_test/flutter_test.dart';
import 'package:gen_floor_fixture/main.dart';

void main() {
  testWidgets('GenFloorApp pumps', (tester) async {
    await tester.pumpWidget(const GenFloorApp());
    expect(find.byType(GenFloorApp), findsOneWidget);
  });
}
