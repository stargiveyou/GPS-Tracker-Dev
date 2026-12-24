// 지점 사진 하나 (지점 설명 카드에서 쓴다, lib/ui/spot_presenter.dart).
// 사진은 /media에서 한 번 받아 캐시에 둔 것을 보여 준다 (lib/net/media_cache.dart).
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../config/sync_policy.dart';
import '../data/bundle.dart';
import '../net/media_cache.dart';

/// 사진 하나. 캐시에 있으면 바로, 없으면 받는 동안 자리만 잡아 둔다. 받지 못하면 설명만 남긴다.
class SpotImageView extends StatefulWidget {
  const SpotImageView({super.key, required this.image, required this.cache});
  final SpotImage image;
  final MediaCache cache;

  @override
  State<SpotImageView> createState() => _SpotImageViewState();
}

class _SpotImageViewState extends State<SpotImageView> {
  // 시간 제한을 둔다: 미리 받기가 같은 경로를 합쳐 기다릴 수 있어, 끝없이 기다리면 그쪽도 멈춘다.
  late Future<File?> _file = widget.cache.file(widget.image.path, timeout: SyncPolicy.mediaRequestTimeout);

  @override
  void didUpdateWidget(SpotImageView old) {
    super.didUpdateWidget(old);
    if (old.image.path != widget.image.path) {
      _file = widget.cache.file(widget.image.path, timeout: SyncPolicy.mediaRequestTimeout);
    }
  }

  @override
  Widget build(BuildContext context) {
    final img = widget.image;
    final ratio = (img.width ?? 0) > 0 && (img.height ?? 0) > 0 ? img.width! / img.height! : 4 / 3;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AspectRatio(
        aspectRatio: ratio,
        child: FutureBuilder<File?>(
          future: _file,
          builder: (context, snap) {
            final f = snap.data;
            if (f != null) return Image.file(f, fit: BoxFit.cover);
            return ColoredBox(
              color: Colors.grey.shade200,
              child: Center(
                child: snap.connectionState == ConnectionState.done
                    ? const Icon(Icons.image_not_supported_outlined)
                    : const CircularProgressIndicator(),
              ),
            );
          },
        ),
      ),
      if (img.caption.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(img.caption, style: Theme.of(context).textTheme.bodySmall),
        ),
    ]);
  }
}
