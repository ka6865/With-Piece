import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:woori_piece/features/album/share_card.dart';
import 'package:woori_piece/map_data/map_asset.dart';

final regions = MapAsset.parse(
  File('assets/map/regions_v1.json').readAsStringSync(),
);

void main() {
  test('카드 문구는 이번 여행 조각 수와 전국 진행률이다', () {
    expect(shareCardHeadline(2, 24, 229), '조각 2개를 채웠어요 · 전국 24 / 229');
  });

  testWidgets('카드는 여행 제목과 지역 이름을 보여 주고 사진은 담지 않는다', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showShareCard(
              context,
              asset: regions,
              title: '속초 바다',
              regionNames: ['속초시', '양양군'],
              tripRegionIds: {'32060', '32410'},
              filledRegionIds: {'32060', '32410', '11010'},
            ),
            child: const Text('열기'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();

    final card = find.byKey(const Key('share-card'));
    expect(card, findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.text('속초 바다')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.text('속초시 · 양양군')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: card,
        matching: find.text('조각 2개를 채웠어요 · 전국 3 / ${regions.features.length}'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.byType(Image)),
      findsNothing,
    );
    expect(find.text('공유하기'), findsOneWidget);
  });
}
