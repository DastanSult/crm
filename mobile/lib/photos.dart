import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'api.dart';
import 'models.dart';
import 'util.dart';

/// Фото заказа: либо уже на сервере ([photo]), либо только что выбрано на телефоне ([bytes]).
class Pic {
  final Photo? photo;
  final Uint8List? bytes;
  const Pic.saved(Photo this.photo) : bytes = null;
  const Pic.added(Uint8List this.bytes) : photo = null;

  ImageProvider image(Api api, {bool thumb = false}) => bytes != null
      ? MemoryImage(bytes!) as ImageProvider
      : NetworkImage(api.photoUrl(photo!.id, thumb: thumb), headers: api.authHeaders);

  String get caption => photo == null ? 'Ещё не сохранено' : [photo!.author, fmtWhen(photo!.createdAt)].where((e) => e.isNotEmpty).join(' · ');
}

/// Спрашивает «камера или галерея» и возвращает снимки, уже уменьшенные для отправки.
Future<List<Uint8List>> pickPhotos(BuildContext context) async {
  final source = await showModalBottomSheet<ImageSource>(
    context: context,
    builder: (c) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('Снять на камеру'), onTap: () => Navigator.pop(c, ImageSource.camera)),
        ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('Выбрать из галереи'), onTap: () => Navigator.pop(c, ImageSource.gallery)),
      ]),
    ),
  );
  if (source == null) return [];
  const side = 2400.0, quality = 88;
  final picker = ImagePicker();
  try {
    final files = source == ImageSource.gallery
        ? await picker.pickMultiImage(maxWidth: side, maxHeight: side, imageQuality: quality)
        : [await picker.pickImage(source: source, maxWidth: side, maxHeight: side, imageQuality: quality)];
    return [for (final f in files) if (f != null) await f.readAsBytes()];
  } catch (_) {
    if (context.mounted) snack(context, source == ImageSource.camera ? 'Не удалось открыть камеру. Проверьте разрешение в настройках телефона' : 'Не удалось открыть фото');
    return [];
  }
}

/// Сетка фото с просмотром по нажатию. [onAdd] показывает плитку «Фото», [canDelete]/[onDelete] — крестик.
class PhotoGrid extends StatelessWidget {
  final Api api;
  final List<Pic> pics;
  final VoidCallback? onAdd;
  final bool busy;
  final bool Function(Pic)? canDelete;
  final void Function(Pic)? onDelete;
  const PhotoGrid({super.key, required this.api, required this.pics, this.onAdd, this.busy = false, this.canDelete, this.onDelete});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GridView.extent(
      maxCrossAxisExtent: 120,
      mainAxisSpacing: 8,
      crossAxisSpacing: 8,
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      physics: const NeverScrollableScrollPhysics(),
      children: [
        for (final (i, p) in pics.indexed)
          Stack(fit: StackFit.expand, children: [
            Semantics(
              button: true,
              label: 'Открыть фото ${i + 1}',
              child: GestureDetector(
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PhotoViewer(api: api, pics: pics, start: i))),
                child: PhotoTile(api: api, pic: p),
              ),
            ),
            if (onDelete != null && !busy && (canDelete?.call(p) ?? true))
              Positioned(
                top: 0,
                right: 0,
                child: IconButton(
                  tooltip: 'Удалить фото',
                  onPressed: () => onDelete!(p),
                  icon: const CircleAvatar(radius: 13, backgroundColor: Color(0xB8080D18), child: Icon(Icons.close, size: 16, color: Colors.white)),
                ),
              ),
          ]),
        if (onAdd != null)
          OutlinedButton(
            onPressed: busy ? null : onAdd,
            style: OutlinedButton.styleFrom(
              padding: EdgeInsets.zero,
              side: BorderSide(color: cs.outline),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            child: busy
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                : const Column(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.add_a_photo_outlined), SizedBox(height: 4), Text('Фото')]),
          ),
      ],
    );
  }
}

class PhotoTile extends StatelessWidget {
  final Api api;
  final Pic pic;
  const PhotoTile({super.key, required this.api, required this.pic});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: ColoredBox(
        color: cs.surfaceContainerHighest,
        child: Image(
          image: pic.image(api, thumb: true),
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => Icon(Icons.broken_image_outlined, color: cs.onSurfaceVariant),
        ),
      ),
    );
  }
}

/// Мелкие превью в списках админа: нажатие остаётся за самой карточкой.
class PhotoStrip extends StatelessWidget {
  final Api api;
  final List<Photo> photos;
  const PhotoStrip({super.key, required this.api, required this.photos});

  @override
  Widget build(BuildContext context) {
    return Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
      for (final p in photos.take(4)) SizedBox.square(dimension: 48, child: PhotoTile(api: api, pic: Pic.saved(p))),
      if (photos.length > 4) Text('ещё ${photos.length - 4}', style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant)),
    ]);
  }
}

/// Фото на весь экран: листать вбок, увеличивать двумя пальцами.
class PhotoViewer extends StatefulWidget {
  final Api api;
  final List<Pic> pics;
  final int start;
  const PhotoViewer({super.key, required this.api, required this.pics, required this.start});

  @override
  State<PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<PhotoViewer> {
  late final pages = PageController(initialPage: widget.start);
  final zoom = TransformationController();
  late int index = widget.start;
  bool zoomed = false;

  @override
  void dispose() {
    pages.dispose();
    zoom.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.pics.length;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(n > 1 ? '${index + 1} из $n' : 'Фото'),
      ),
      body: Column(children: [
        Expanded(
          child: PageView.builder(
            controller: pages,
            physics: zoomed ? const NeverScrollableScrollPhysics() : null, // увеличенное фото двигаем, а не листаем
            itemCount: n,
            onPageChanged: (i) => setState(() {
              index = i;
              zoom.value = Matrix4.identity();
            }),
            itemBuilder: (_, i) => InteractiveViewer(
              transformationController: i == index ? zoom : null,
              maxScale: 6,
              onInteractionEnd: (_) => setState(() => zoomed = zoom.value.getMaxScaleOnAxis() > 1.01),
              child: Center(
                child: Image(
                  image: widget.pics[i].image(widget.api),
                  fit: BoxFit.contain,
                  loadingBuilder: (_, child, p) => p == null ? child : const CircularProgressIndicator(color: Colors.white),
                  errorBuilder: (_, _, _) => const Text('Фото не загрузилось', style: TextStyle(color: Colors.white)),
                ),
              ),
            ),
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(padding: const EdgeInsets.all(14), child: Text(widget.pics[index].caption, style: const TextStyle(color: Colors.white70))),
        ),
      ]),
    );
  }
}
