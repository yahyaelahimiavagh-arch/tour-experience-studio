import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/main.dart';

void main() {
  testWidgets('Foundation clearly labels unavailable media', (tester) async {
    await tester.pumpWidget(const TourExperienceStudio());
    expect(find.text('Choose your role'), findsOneWidget);
    expect(find.text('Foundation preview — live sessions are not connected.'),
        findsOneWidget);
    expect(find.text('Director'), findsOneWidget);
    expect(find.text('Assistant'), findsOneWidget);
    expect(find.text('Guest'), findsOneWidget);
  });
}
