import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../app_controller.dart';
import '../models.dart';
import '../widgets/memory_map.dart';

class CheckInEditor extends StatefulWidget {
  final AppController controller;
  final CheckIn? existing;
  final String? recoveredPhoto;
  const CheckInEditor({
    super.key,
    required this.controller,
    this.existing,
    this.recoveredPhoto,
  });
  @override
  State<CheckInEditor> createState() => _CheckInEditorState();
}

class _CheckInEditorState extends State<CheckInEditor> {
  late final TextEditingController _title;
  late final TextEditingController _note;
  final List<String> _photos = [];
  String? get _photo => _photos.firstOrNull;
  GeoSample? _location;
  String? _locationError;
  bool _locating = false;
  bool _saving = false;
  @override
  void initState() {
    super.initState();
    _title = TextEditingController(text: widget.existing?.title ?? '');
    _note = TextEditingController(text: widget.existing?.note ?? '');
    _photos.addAll(
      widget.existing?.allPhotoPaths ??
          [if (widget.recoveredPhoto != null) widget.recoveredPhoto!],
    );
    _location = widget.existing?.location;
    if (widget.existing == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _locate());
    }
  }

  Future<void> _locate() async {
    if (_locating) return;
    setState(() {
      _locating = true;
      _locationError = null;
    });
    try {
      final location = await widget.controller.locate();
      if (mounted) setState(() => _location = location);
    } catch (error) {
      if (mounted) {
        setState(
          () => _locationError = error is PlatformException
              ? error.message
              : error.toString().replaceFirst('Bad state: ', ''),
        );
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _pick(ImageSource source) async {
    try {
      if (_photos.length >= 9) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('一次打卡最多保存 9 张照片。')));
        return;
      }
      final picker = ImagePicker();
      final images = source == ImageSource.gallery
          ? await picker.pickMultiImage(requestFullMetadata: false)
          : [
              ?await picker.pickImage(
                source: source,
                requestFullMetadata: false,
              ),
            ];
      if (!mounted) return;
      final combined = {
        ..._photos,
        ...images.map((image) => image.path),
      }.toList();
      setState(() {
        _photos.clear();
        _photos.addAll(combined.take(9));
      });
      if (combined.length > 9 && mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('已保留前 9 张照片，可以移除后重新选择。')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('照片暂时无法打开：$e')));
      }
    }
  }

  Future<void> _save() async {
    if (!widget.controller.signedIn) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请先登录账号，再保存打卡。')));
      return;
    }
    if (_title.text.trim().isEmpty &&
        _note.text.trim().isEmpty &&
        _photo == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('加一张照片，或写几句话再保存。')));
      return;
    }
    setState(() => _saving = true);
    try {
      final old = widget.existing;
      if (old != null) {
        final paths = <String>[];
        for (final path in _photos) {
          paths.add(
            old.allPhotoPaths.contains(path)
                ? path
                : await widget.controller.repository.importPhoto(path),
          );
        }
        await widget.controller.repository.saveCheckIn(
          CheckIn(
            id: old.id,
            title: _title.text.trim().isEmpty ? '路上的一刻' : _title.text.trim(),
            note: _note.text.trim(),
            photoPath: paths.firstOrNull,
            photoPaths: paths,
            location: _location,
            createdAt: old.createdAt,
            routeId: old.routeId,
            isDemo: old.isDemo,
          ),
        );
        widget.controller.refresh();
        await widget.controller.recordEdited(old.routeId);
      } else {
        await widget.controller.addCheckIn(
          title: _title.text,
          note: _note.text,
          photoPath: _photo,
          photoPaths: _photos,
          location: _location,
        );
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('保存失败，内容还在这里：$e')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.existing == null ? '记下这一刻' : '编辑这一刻')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 25),
        children: [
          Container(
            height: 230,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: const Color(0xFFE8F0E3),
              borderRadius: BorderRadius.circular(24),
            ),
            child: _photo == null
                ? const Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.add_a_photo_outlined, size: 38, color: forest),
                      SizedBox(height: 12),
                      Text('给这一刻留张照片', style: TextStyle(color: forest)),
                    ],
                  )
                : memoryPhoto(_photo),
          ),
          const SizedBox(height: 12),
          if (_photos.isNotEmpty) ...[
            Text(
              '${_photos.length} / 9 张 · 第一张为封面，点箭头调整顺序',
              style: const TextStyle(fontSize: 12, color: forest),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 108,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _photos.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, index) => SizedBox(
                  width: 92,
                  child: Column(
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: SizedBox(
                            width: 92,
                            child: memoryPhoto(_photos[index]),
                          ),
                        ),
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          IconButton(
                            tooltip: '照片前移',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 40,
                              minHeight: 40,
                            ),
                            iconSize: 18,
                            onPressed: _saving || index == 0
                                ? null
                                : () => setState(() {
                                    final path = _photos.removeAt(index);
                                    _photos.insert(index - 1, path);
                                  }),
                            icon: const Icon(Icons.arrow_back),
                          ),
                          IconButton(
                            tooltip: '移除这张照片',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 40,
                              minHeight: 40,
                            ),
                            iconSize: 18,
                            onPressed: _saving
                                ? null
                                : () => setState(() => _photos.removeAt(index)),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _saving ? null : () => _pick(ImageSource.camera),
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('拍照'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _saving ? null : () => _pick(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('从相册选'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 17),
          TextField(
            controller: _title,
            maxLength: 40,
            decoration: const InputDecoration(
              labelText: '给这一刻起个名字',
              hintText: '山风经过的地方',
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _note,
            minLines: 4,
            maxLines: 8,
            maxLength: 2000,
            decoration: const InputDecoration(
              labelText: '写几句话',
              alignLabelWithHint: true,
              hintText: '风景、偶遇，或者今天的心情……',
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.location_on_outlined,
                      color: forest,
                      size: 18,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _locating
                            ? '正在获取当前位置…'
                            : _location == null
                            ? '暂未获取位置'
                            : '已记录打卡位置',
                        style: const TextStyle(fontSize: 13, color: forest),
                      ),
                    ),
                    TextButton(
                      onPressed: _locating ? null : _locate,
                      child: Text(widget.existing != null ? '更新定位' : '重试'),
                    ),
                  ],
                ),
                if (_location != null)
                  Text(
                    '${_location!.latitude.toStringAsFixed(6)}, ${_location!.longitude.toStringAsFixed(6)}\n海拔 ${_location!.altitude?.toStringAsFixed(1) ?? '—'} m   精度 ±${_location!.accuracy?.toStringAsFixed(0) ?? '—'} m',
                    style: const TextStyle(
                      fontSize: 12,
                      height: 1.8,
                      color: Color(0xFF69776D),
                    ),
                  ),
                if (_locationError != null)
                  Text(
                    _locationError!,
                    style: const TextStyle(fontSize: 12, color: clay),
                  ),
                if (_location == null)
                  const Text(
                    '也可以先保存为待补位置的私人记录。',
                    style: TextStyle(fontSize: 11, color: Color(0xFF69776D)),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 17),
          const Row(
            children: [
              Icon(Icons.lock_outline, color: forest, size: 14),
              SizedBox(width: 7),
              Expanded(
                child: Text(
                  '先为自己留下，分享时再决定公开哪些内容。',
                  style: TextStyle(fontSize: 12, color: Color(0xFF69776D)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: _saving ? null : _save,
            icon: _saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.check, size: 18),
            label: Text(
              _saving
                  ? '正在保存…'
                  : _location == null
                  ? '存为私人记录 · 待补位置'
                  : '存为自己的记录',
            ),
          ),
        ],
      ),
    ),
  );

  @override
  void dispose() {
    _title.dispose();
    _note.dispose();
    super.dispose();
  }
}
