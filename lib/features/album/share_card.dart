import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:share_plus/share_plus.dart';

import '../../map_data/map_asset.dart';
import '../map/view/mini_puzzle_map.dart';

// '이번에 채운 조각' 공유 카드(수익화 설계 3장). 기기에서 그려 공유 시트로만 내보내며 서버로 보내지 않는다.
// 여행 사진은 넣지 않는다. 지도와 조각 수, 지역 이름만 담기므로 누를 때 미리 보여 주고 고르게 한다
String shareCardHeadline(int tripPieces, int filled, int total) =>
    '조각 $tripPieces개를 채웠어요 · 전국 $filled / $total';

Future<void> showShareCard(
  BuildContext context, {
  required MapAsset asset,
  required String title,
  required List<String> regionNames,
  required Set<String> tripRegionIds,
  required Set<String> filledRegionIds,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => _ShareCardSheet(
    asset: asset,
    title: title,
    regionNames: regionNames,
    tripRegionIds: tripRegionIds,
    filledRegionIds: filledRegionIds,
  ),
);

class _ShareCardSheet extends StatefulWidget {
  const _ShareCardSheet({
    required this.asset,
    required this.title,
    required this.regionNames,
    required this.tripRegionIds,
    required this.filledRegionIds,
  });

  final MapAsset asset;
  final String title;
  final List<String> regionNames;
  final Set<String> tripRegionIds;
  final Set<String> filledRegionIds;

  @override
  State<_ShareCardSheet> createState() => _ShareCardSheetState();
}

class _ShareCardSheetState extends State<_ShareCardSheet> {
  final _boundary = GlobalKey();
  bool _sharing = false;

  Future<void> _share() async {
    setState(() => _sharing = true);
    try {
      final box = context.findRenderObject() as RenderBox?;
      final boundary =
          _boundary.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 3);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile.fromData(
              png!.buffer.asUint8List(),
              mimeType: 'image/png',
              name: 'woori-piece.png',
            ),
          ],
          // iPad는 공유 창을 띄울 위치가 필요하다
          sharePositionOrigin: box == null
              ? null
              : box.localToGlobal(Offset.zero) & box.size,
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('카드를 공유하지 못했어요')));
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final total = widget.asset.features.length;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            RepaintBoundary(
              key: _boundary,
              child: Container(
                key: const Key('share-card'),
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '이번에 채운 조각',
                      style: text.labelLarge?.copyWith(color: scheme.primary),
                    ),
                    const SizedBox(height: 4),
                    Text(widget.title, style: text.titleLarge),
                    const SizedBox(height: 4),
                    Text(
                      widget.regionNames.join(' · '),
                      style: text.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 260,
                      child: MiniPuzzleMap(
                        asset: widget.asset,
                        visitedRegionIds: widget.filledRegionIds,
                        snapRegionIds: widget.tripRegionIds,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      shareCardHeadline(
                        widget.tripRegionIds.length,
                        widget.filledRegionIds.length,
                        total,
                      ),
                      style: text.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '우리들의 조각',
                      style: text.labelMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '카드에는 지도와 지역 이름이 담겨요. 사진은 담기지 않아요.',
              style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _sharing ? null : _share,
              icon: const Icon(Icons.ios_share),
              label: const Text('공유하기'),
            ),
          ],
        ),
      ),
    );
  }
}
