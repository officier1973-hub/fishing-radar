import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import '../models/diary_entry.dart';
import '../models/fishing_spot.dart';
import '../services/diary_service.dart';

class ReportResult {
  final FishingSpot spot;
  final Uint8List? photoBytes;
  final String photoExt;

  const ReportResult({
    required this.spot,
    this.photoBytes,
    this.photoExt = 'jpg',
  });
}

class ReportPage extends StatefulWidget {
  final LatLng initialPoint;
  final FishingSpot? existingSpot;
  final SpotCategory? initialCategory;

  const ReportPage({
    super.key,
    required this.initialPoint,
    this.existingSpot,
    this.initialCategory,
  });

  @override
  State<ReportPage> createState() => _ReportPageState();
}

class _ReportPageState extends State<ReportPage> {
  final _formKey = GlobalKey<FormState>();
  final _picker = ImagePicker();
  final _diaryService = DiaryService();

  late SpotCategory _category;
  late final TextEditingController _depthController;
  late final TextEditingController _speciesController;
  late final TextEditingController _weightController;
  late final TextEditingController _commentController;
  late final TextEditingController _radiusController;

  late String _bottomType;
  late bool _isPrivateCircle;
  DateTime? _forbiddenUntil;

  Uint8List? _pickedPhotoBytes;
  String? _pickedPhotoPath;
  String _pickedPhotoExt = 'jpg';
  bool _removeExistingPhoto = false;
  List<TackleTemplate> _tackles = [];

  static const _bottomOptions = [
    'Бровка / свал',
    'Яма',
    'Ракушечник',
    'Коряжник',
    'Ил / ровный стол',
    'Песок / камень',
  ];

  static const _slipwayOptions = [
    'Бетонный слип',
    'Щебень / твёрдый берег',
    'Песчаный спуск',
    'Дикий берег (грунт)',
    'Понтон / причал',
  ];

  static const _hazardOptions = [
    'Песчаная мель / коса',
    'Каменистая гряда',
    'Топляк / коряги',
    'Затопленные сваи / баржа',
    'Мелководье с травой',
  ];

  static const _forbiddenOptions = [
    'Нерестовый участок',
    'Зимовальная яма',
    'Охранная / санитарная зона',
    'Запрет моторов / навигации',
    'Водозабор / ГЭС / плотина',
  ];

  bool get _isEditing => widget.existingSpot != null;

  List<String> _optionsFor(SpotCategory cat) {
    return switch (cat) {
      SpotCategory.fishingSpot => _bottomOptions,
      SpotCategory.slipway => _slipwayOptions,
      SpotCategory.hazard => _hazardOptions,
      SpotCategory.forbidden => _forbiddenOptions,
    };
  }

  String _defaultTitleFor(SpotCategory cat) {
    return switch (cat) {
      SpotCategory.fishingSpot => 'Судак',
      SpotCategory.slipway => 'Слип / спуск лодки',
      SpotCategory.hazard => 'Мель / топляк',
      SpotCategory.forbidden => 'Запретная зона',
    };
  }

  String _defaultDepthFor(SpotCategory cat) {
    return switch (cat) {
      SpotCategory.fishingSpot => '4.5',
      SpotCategory.hazard => '0.8',
      SpotCategory.slipway || SpotCategory.forbidden => '',
    };
  }

  @override
  void initState() {
    super.initState();
    final e = widget.existingSpot;
    _category = e?.category ?? widget.initialCategory ?? SpotCategory.fishingSpot;

    final initialDepth = e != null
        ? (e.category.isInfrastructure && e.depthMeters <= 0
            ? ''
            : e.depthMeters.toString())
        : _defaultDepthFor(_category);

    _depthController = TextEditingController(text: initialDepth);
    _speciesController = TextEditingController(
      text: e != null ? e.fishSpecies : _defaultTitleFor(_category),
    );
    _weightController = TextEditingController(
      text: e?.fishWeightKg != null ? e!.fishWeightKg.toString() : '',
    );
    _commentController = TextEditingController(text: e?.comment ?? '');
    _radiusController = TextEditingController(
      text: e?.forbiddenRadiusMeters != null ? e!.forbiddenRadiusMeters.toString() : '100',
    );
    _forbiddenUntil = e?.forbiddenUntil;
    
    _bottomType = e?.bottomType ?? _optionsFor(_category).first;
    _isPrivateCircle = e?.isPrivateCircle ?? false;
    _pickedPhotoPath = e?.localPhotoPath;
    _loadTackles();
  }

  void _onCategoryChanged(SpotCategory next) {
    if (next == _category) return;
    final defaultTitles = {
      'судак',
      'слип / спуск лодки',
      'мель / топляк',
      'запретная зона',
      '',
    };
    final defaultDepths = {'4.5', '0.8', '', '0', '0.0'};

    setState(() {
      _category = next;
      if (defaultTitles.contains(_speciesController.text.trim().toLowerCase())) {
        _speciesController.text = _defaultTitleFor(next);
      }
      if (defaultDepths.contains(_depthController.text.trim().replaceAll(',', '.'))) {
        _depthController.text = _defaultDepthFor(next);
      }
      final opts = _optionsFor(next);
      if (!opts.contains(_bottomType)) {
        _bottomType = opts.first;
      }
      if (!_isEditing && next.isInfrastructure) {
        _isPrivateCircle = false;
      }
    });
  }

  Future<void> _loadTackles() async {
    final list = await _diaryService.loadTackles();
    if (!mounted) return;
    setState(() => _tackles = list);
  }

  void _applyTackleTemplate(TackleTemplate t) {
    final detail = t.lure.trim().isNotEmpty ? '${t.name} (${t.lure})' : t.name;
    final tag = 'Снасть: $detail';
    final current = _commentController.text.trim();
    if (current.contains(tag)) return;
    _commentController.text = current.isEmpty ? tag : '$current\n$tag';
  }

  @override
  void dispose() {
    _depthController.dispose();
    _speciesController.dispose();
    _weightController.dispose();
    _commentController.dispose();
    _radiusController.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto(ImageSource source) async {
    try {
      final file = await _picker.pickImage(
        source: source,
        maxWidth: 1280,
        imageQuality: 75,
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      final parts = file.name.split('.');
      final ext = parts.length > 1 ? parts.last.toLowerCase() : 'jpg';
      if (!mounted) return;
      setState(() {
        _pickedPhotoBytes = bytes;
        _pickedPhotoPath = file.path;
        _pickedPhotoExt = ext;
        _removeExistingPhoto = false;
      });
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось выбрать фото')),
      );
    }
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;

    final rawDepth = _depthController.text.trim().replaceAll(',', '.');
    final depth = rawDepth.isEmpty ? 0.0 : double.parse(rawDepth);

    final weightText = _weightController.text.trim().replaceAll(',', '.');
    final weight = _category.isInfrastructure || weightText.isEmpty
        ? null
        : double.tryParse(weightText);

    final rawTitle = _speciesController.text.trim();
    final titleOrSpecies =
        rawTitle.isEmpty ? _defaultTitleFor(_category) : rawTitle;

    final radiusText = _radiusController.text.trim();
    final radius = radiusText.isEmpty ? 100 : int.tryParse(radiusText) ?? 100;

    final base = widget.existingSpot;
    final spot = base != null
        ? base.copyWith(
            category: _category,
            depthMeters: depth,
            bottomType: _bottomType,
            fishSpecies: titleOrSpecies,
            fishWeightKg: weight,
            clearWeight: weight == null,
            comment: _commentController.text.trim(),
            isPrivateCircle: _isPrivateCircle,
            clearPhotoUrl: _removeExistingPhoto,
            localPhotoPath: _pickedPhotoPath,
            clearLocalPhotoPath: _removeExistingPhoto,
            forbiddenRadiusMeters: _category == SpotCategory.forbidden ? radius : null,
            forbiddenUntil: _category == SpotCategory.forbidden ? _forbiddenUntil : null,
          )
        : FishingSpot(
            id: 'local-${DateTime.now().millisecondsSinceEpoch}',
            category: _category,
            latitude: widget.initialPoint.latitude,
            longitude: widget.initialPoint.longitude,
            depthMeters: depth,
            bottomType: _bottomType,
            fishSpecies: titleOrSpecies,
            fishWeightKg: weight,
            comment: _commentController.text.trim(),
            isPrivateCircle: _isPrivateCircle,
            localPhotoPath: _pickedPhotoPath,
            createdAt: DateTime.now(),
            forbiddenRadiusMeters: _category == SpotCategory.forbidden ? radius : null,
            forbiddenUntil: _category == SpotCategory.forbidden ? _forbiddenUntil : null,
          );

    Navigator.of(context).pop(
      ReportResult(
        spot: spot,
        photoBytes: _pickedPhotoBytes,
        photoExt: _pickedPhotoExt,
      ),
    );
  }

  IconData _categoryIcon(SpotCategory cat) {
    return switch (cat) {
      SpotCategory.fishingSpot => Icons.phishing,
      SpotCategory.slipway => Icons.directions_boat,
      SpotCategory.hazard => Icons.warning_amber_rounded,
      SpotCategory.forbidden => Icons.do_not_disturb_on,
    };
  }

  Color _categoryColor(SpotCategory cat) {
    return switch (cat) {
      SpotCategory.fishingSpot => const Color(0xFF006D77),
      SpotCategory.slipway => Colors.teal.shade700,
      SpotCategory.hazard => Colors.deepOrange.shade700,
      SpotCategory.forbidden => Colors.red.shade700,
    };
  }

  @override
  Widget build(BuildContext context) {
    final baseOptions = _optionsFor(_category);
    final options = baseOptions.contains(_bottomType)
        ? baseOptions
        : [_bottomType, ...baseOptions];

    final existingUrl =
        _removeExistingPhoto ? null : widget.existingSpot?.photoUrl;
    final hasLocalFile = !_removeExistingPhoto &&
        _pickedPhotoBytes == null &&
        _pickedPhotoPath != null &&
        File(_pickedPhotoPath!).existsSync();

    final isInfra = _category.isInfrastructure;

    final depthLabel = switch (_category) {
      SpotCategory.fishingSpot => 'Глубина (метры)',
      SpotCategory.hazard => 'Глубина над мелью / препятствием, м (необязательно)',
      SpotCategory.slipway ||
      SpotCategory.forbidden =>
        'Глубина у берега, м (необязательно)',
    };

    final typeLabel = switch (_category) {
      SpotCategory.fishingSpot => 'Структура дна / рельеф',
      SpotCategory.slipway => 'Покрытие и подъезд',
      SpotCategory.hazard => 'Характер препятствия',
      SpotCategory.forbidden => 'Причина ограничения',
    };

    final titleLabel = switch (_category) {
      SpotCategory.fishingSpot => 'Вид рыбы',
      SpotCategory.slipway => 'Название / ориентир слипа',
      SpotCategory.hazard => 'Что за препятствие (кратко)',
      SpotCategory.forbidden => 'Название / описание зоны',
    };

    final commentLabel = switch (_category) {
      SpotCategory.fishingSpot => 'Заметка (приманка, время, погода)',
      SpotCategory.slipway =>
        'Подробности (подъезд с прицепом, платный/бесплатный, ориентиры)',
      SpotCategory.hazard =>
        'Подробности (размер мели, торчащие коряги, как обойти)',
      SpotCategory.forbidden =>
        'Подробности (границы зоны, сроки запрета, аншлаги)',
    };

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _isEditing
              ? 'Редактировать отметку'
              : (isInfra ? _category.label : 'Новая точка / отчёт'),
        ),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: ListTile(
                leading: const Icon(Icons.place),
                title: const Text('Координаты точки'),
                subtitle: Text(
                  '${widget.initialPoint.latitude.toStringAsFixed(5)}, '
                  '${widget.initialPoint.longitude.toStringAsFixed(5)}',
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Категория отметки',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: SpotCategory.values.map((cat) {
                final selected = _category == cat;
                final color = _categoryColor(cat);
                return ChoiceChip(
                  avatar: Icon(
                    _categoryIcon(cat),
                    size: 18,
                    color: selected ? Colors.white : color,
                  ),
                  label: Text(cat.shortLabel),
                  selected: selected,
                  selectedColor: color,
                  labelStyle: TextStyle(
                    color: selected ? Colors.white : null,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                  ),
                  onSelected: (_) => _onCategoryChanged(cat),
                );
              }).toList(),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _speciesController,
              decoration: InputDecoration(
                labelText: titleLabel,
                border: const OutlineInputBorder(),
                prefixIcon: Icon(_categoryIcon(_category)),
              ),
              validator: (v) {
                if (!isInfra && (v == null || v.trim().isEmpty)) {
                  return 'Укажите рыбу';
                }
                return null;
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _depthController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: depthLabel,
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.water),
              ),
              validator: (v) {
                final raw = (v ?? '').trim().replaceAll(',', '.');
                if (raw.isEmpty) {
                  return isInfra ? null : 'Укажите реальную глубину (0.1 – 200 м)';
                }
                final val = double.tryParse(raw);
                if (val == null ||
                    (!isInfra && val <= 0) ||
                    (isInfra && val < 0) ||
                    val > 200) {
                  return isInfra
                      ? 'Укажите корректную глубину (0 – 200 м)'
                      : 'Укажите реальную глубину (0.1 – 200 м)';
                }
                return null;
              },
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              key: ValueKey('bottom-${_category.id}'),
              initialValue: _bottomType,
              decoration: InputDecoration(
                labelText: typeLabel,
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.layers),
              ),
              items: options
                  .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                  .toList(),
              onChanged: (v) {
                if (v != null) setState(() => _bottomType = v);
              },
            ),
            if (!isInfra) ...[
              const SizedBox(height: 16),
              TextFormField(
                controller: _weightController,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Вес трофея, кг (необязательно)',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.scale),
                ),
              ),
              if (_tackles.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(
                  'Подставить снасть из дневника',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: _tackles
                      .map(
                        (t) => ActionChip(
                          avatar: const Icon(Icons.phishing, size: 16),
                          label: Text(t.name),
                          onPressed: () => _applyTackleTemplate(t),
                        ),
                      )
                      .toList(),
                ),
              ],
            ],
            const SizedBox(height: 16),
            TextFormField(
              controller: _commentController,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: commentLabel,
                border: const OutlineInputBorder(),
              ),
            ),
            if (_category == SpotCategory.forbidden) ...[
              const SizedBox(height: 16),
              TextFormField(
                controller: _radiusController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Радиус запретной зоны, м',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.radar),
                ),
                validator: (v) {
                  final val = int.tryParse(v?.trim() ?? '');
                  if (val == null || val < 10 || val > 5000) {
                    return 'Укажите радиус от 10 до 5000 м';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 16),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.calendar_today),
                title: const Text('Срок действия запрета до'),
                subtitle: Text(_forbiddenUntil != null 
                    ? '${_forbiddenUntil!.day.toString().padLeft(2, '0')}.${_forbiddenUntil!.month.toString().padLeft(2, '0')}.${_forbiddenUntil!.year}' 
                    : 'Не указан (бессрочно)'),
                trailing: const Icon(Icons.edit),
                onTap: () async {
                  final now = DateTime.now();
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: _forbiddenUntil ?? DateTime(now.year + 1, now.month, now.day),
                    firstDate: now,
                    lastDate: DateTime(now.year + 10, 12, 31),
                  );
                  if (picked != null && mounted) {
                    setState(() => _forbiddenUntil = picked);
                  }
                },
              ),
            ],
            const SizedBox(height: 16),
            Text(
              isInfra
                  ? 'Фото места (подъезд, ориентир, знак)'
                  : 'Фото улова или приманки',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: 8),
            if (_pickedPhotoBytes != null ||
                hasLocalFile ||
                existingUrl != null) ...[
              Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: SizedBox(
                      height: 180,
                      width: double.infinity,
                      child: _pickedPhotoBytes != null
                          ? Image.memory(_pickedPhotoBytes!, fit: BoxFit.cover)
                          : hasLocalFile
                              ? Image.file(
                                  File(_pickedPhotoPath!),
                                  fit: BoxFit.cover,
                                )
                              : Image.network(
                                  existingUrl!,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) => Container(
                                    color: Colors.black12,
                                    alignment: Alignment.center,
                                    child: const Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.broken_image_outlined),
                                        SizedBox(height: 4),
                                        Text('Фото недоступно офлайн'),
                                      ],
                                    ),
                                  ),
                                ),
                    ),
                  ),
                  Positioned(
                    top: 8,
                    right: 8,
                    child: IconButton.filled(
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.black54,
                      ),
                      icon: const Icon(Icons.close, color: Colors.white),
                      onPressed: () => setState(() {
                        _pickedPhotoBytes = null;
                        _pickedPhotoPath = null;
                        _removeExistingPhoto = true;
                      }),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
            ],
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _pickPhoto(ImageSource.camera),
                    icon: const Icon(Icons.camera_alt_outlined),
                    label: const Text('Камера'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _pickPhoto(ImageSource.gallery),
                    icon: const Icon(Icons.photo_library_outlined),
                    label: const Text('Галерея'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Круг доверия (скрыть точную точку)'),
              subtitle: Text(
                isInfra
                    ? 'Для слипов, мелей и запретных зон лучше оставлять точку открытой для всех'
                    : 'Другим рыбакам покажется смещённая зона радиусом 250 м; точные координаты видите только вы',
              ),
              value: _isPrivateCircle,
              onChanged: (v) => setState(() => _isPrivateCircle = v),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: _submit,
              icon: const Icon(Icons.save),
              label: Text(
                _isEditing ? 'Сохранить изменения' : 'Сохранить на карту',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
