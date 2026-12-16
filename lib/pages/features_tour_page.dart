import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Сервис хранения настройки показа обзора возможностей при старте.
///
/// ВАЖНО: при добавлении или изменении функционала приложения
/// обязательно обновляйте список [FeaturesTourPage.slides] ниже!
class FeatureTourService {
  static const String prefsDisabledKey = 'features_tour_disabled_v1';
  static const String catalogUpdatedDate = '18.12.2026';

  static Future<bool> isStartupDisabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(prefsDisabledKey) ?? false;
  }

  static Future<void> setStartupDisabled(bool disabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(prefsDisabledKey, disabled);
  }

  static Future<bool> shouldShowOnStartup() async {
    return !(await isStartupDisabled());
  }
}

class FeatureSlideItem {
  final IconData icon;
  final Color accentColor;
  final String badge;
  final String title;
  final String subtitle;
  final List<String> bullets;

  const FeatureSlideItem({
    required this.icon,
    required this.accentColor,
    required this.badge,
    required this.title,
    required this.subtitle,
    required this.bullets,
  });
}

class FeaturesTourPage extends StatefulWidget {
  final bool isStartupFlow;
  final VoidCallback? onFinished;

  const FeaturesTourPage({
    super.key,
    this.isStartupFlow = false,
    this.onFinished,
  });

  /// Актуальный перечень возможностей FishRadar (обновляется при каждом релизе/фиче).
  static const List<FeatureSlideItem> slides = [
    FeatureSlideItem(
      icon: Icons.layers_outlined,
      accentColor: Color(0xFF00A896),
      badge: 'Карты и офлайн',
      title: 'Карты, поиск и работа без сети',
      subtitle:
          'Находите нужные водоёмы и берите карты с собой в автономный выезд.',
      bullets: [
        'Быстрый поиск водоёмов, городов и переход по точным координатам прямо на карте.',
        'Режимы «Карта», «Спутник» и «Гибрид», плюс слой водных знаков и фарватера.',
        'Подгрузка шлюзов, плотин и береговых слипов по кнопке в нужном квадрате.',
        'Наложение лоций, карт глубин и исторических карт (.mbtiles или URL-слои XYZ/TMS) с прозрачностью 10–100%.',
        'Скачивание видимого участка карты на телефон и авто-кеш просмотренных областей на 30 дней.',
      ],
    ),
    FeatureSlideItem(
      icon: Icons.add_location_alt_outlined,
      accentColor: Color(0xFF028090),
      badge: 'Точки и безопасность',
      title: 'Точки клёва и инфраструктура воды',
      subtitle:
          'Фиксируйте уловистые бровки и важные ориентиры водоёма на одной карте.',
      bullets: [
        'Отметки клёва с глубиной, структурой дна, видом рыбы, весом трофея и фото.',
        'Инфраструктурные категории: «Слип / спуск лодки», «Опасная мель / топляк» и «Запретная зона» с настраиваемым радиусом (10–5000 м) и сроком действия.',
        'Умная кластеризация: при отдалении карты близкие точки группируются в удобные маркеры, а при приближении раскрываются детально.',
        'Фильтры по категориям, диапазонам глубин, видам рыбы и своим отметкам.',
        '«Круги доверия»: скрытие точной координаты в зоне 250 м и обмен кодами с друзьями.',
      ],
    ),
    FeatureSlideItem(
      icon: Icons.route_outlined,
      accentColor: Color(0xFF3A86FF),
      badge: 'Навигация и GPX',
      title: 'Треки лодки, курс и GPX-обмен',
      subtitle:
          'Полноценные навигационные инструменты прямо на экране карты.',
      bullets: [
        'Запись GPS-треков прохода лодки с расчётом дистанции и скорости.',
        'Кнопка «К старту (на берег)» и прокладка курса к любой отметке с азимутом.',
        'Линейка расстояний по точкам и дальномерные кольца от 25 до 500 метров.',
        'Экспорт и импорт в формате GPX 1.1 для эхолотов, навигаторов и резервных копий.',
      ],
    ),
    FeatureSlideItem(
      icon: Icons.wb_sunny_outlined,
      accentColor: Color(0xFFF4A261),
      badge: 'Прогноз и правила',
      title: 'Погода, индекс клёва и запреты',
      subtitle:
          'Оценивайте условия на водоёме ещё до выхода на воду.',
      bullets: [
        'Почасовой прогноз ветра, порывов, давления, осадков и температуры в любой точке карты.',
        'Расчёт индекса клёва (0–100) с понятной расшифровкой влияния погоды.',
        'Региональный справочник нерестовых запретов с автоопределением водоёма.',
      ],
    ),
    FeatureSlideItem(
      icon: Icons.cloud_sync_outlined,
      accentColor: Color(0xFF2EC4B6),
      badge: 'Дневник и облако',
      title: 'Личный дневник, треки и синхронизация',
      subtitle:
          'Систематизируйте свой опыт, сохраняйте данные в облаке и общайтесь с рыбаками.',
      bullets: [
        'Офлайн-дневник выездов со статистикой, привязкой к погоде и шаблонами снастей.',
        'Облачная синхронизация: ваши выезды и GPS-треки лодки надёжно хранятся в базе и не пропадут при смене устройства.',
        'Живой чат по водоёмам и регионам для обмена оперативной обстановкой.',
      ],
    ),
  ];

  @override
  State<FeaturesTourPage> createState() => _FeaturesTourPageState();
}

class _FeaturesTourPageState extends State<FeaturesTourPage> {
  final PageController _pageController = PageController();
  int _currentIndex = 0;
  bool _disableOnStartup = false;
  bool _prefLoaded = false;

  @override
  void initState() {
    super.initState();
    _loadPreference();
  }

  Future<void> _loadPreference() async {
    final disabled = await FeatureTourService.isStartupDisabled();
    if (!mounted) return;
    setState(() {
      _disableOnStartup = disabled;
      _prefLoaded = true;
    });
  }

  Future<void> _toggleDisableOnStartup(bool value) async {
    setState(() => _disableOnStartup = value);
    await FeatureTourService.setStartupDisabled(value);
  }

  void _complete() {
    if (widget.onFinished != null) {
      widget.onFinished!();
    } else if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final slides = FeaturesTourPage.slides;
    final isLast = _currentIndex == slides.length - 1;

    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0xFF041E2B),
              Color(0xFF073242),
              Color(0xFF0A4352),
            ],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 12, 6),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.radar,
                        color: Color(0xFF4CC9F0),
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Возможности FishRadar',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            'Обновлено ${FeatureTourService.catalogUpdatedDate}',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.65),
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: _complete,
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white70,
                      ),
                      child: Text(
                        widget.isStartupFlow ? 'Пропустить' : 'Закрыть',
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: PageView.builder(
                  controller: _pageController,
                  itemCount: slides.length,
                  onPageChanged: (idx) => setState(() => _currentIndex = idx),
                  itemBuilder: (ctx, index) {
                    final slide = slides[index];
                    return SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                      child: Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.14),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 52,
                                  height: 52,
                                  decoration: BoxDecoration(
                                    color:
                                        slide.accentColor.withValues(alpha: 0.22),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: slide.accentColor
                                          .withValues(alpha: 0.6),
                                    ),
                                  ),
                                  child: Icon(
                                    slide.icon,
                                    color: Colors.white,
                                    size: 28,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: slide.accentColor
                                            .withValues(alpha: 0.25),
                                        borderRadius: BorderRadius.circular(20),
                                      ),
                                      child: Text(
                                        '${index + 1}/${slides.length} • ${slide.badge}',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 18),
                            Text(
                              slide.title,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 22,
                                fontWeight: FontWeight.bold,
                                height: 1.2,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              slide.subtitle,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.80),
                                fontSize: 14,
                                height: 1.35,
                              ),
                            ),
                            const SizedBox(height: 16),
                            ...slide.bullets.map(
                              (line) => Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.only(top: 3),
                                      child: Icon(
                                        Icons.check_circle_outline,
                                        size: 18,
                                        color: slide.accentColor,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        line,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 14,
                                          height: 1.35,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: List.generate(slides.length, (i) {
                        final active = i == _currentIndex;
                        return AnimatedContainer(
                          duration: const Duration(milliseconds: 220),
                          margin: const EdgeInsets.symmetric(horizontal: 4),
                          width: active ? 22 : 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: active
                                ? const Color(0xFF4CC9F0)
                                : Colors.white.withValues(alpha: 0.28),
                            borderRadius: BorderRadius.circular(8),
                          ),
                        );
                      }),
                    ),
                    const SizedBox(height: 10),
                    InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: _prefLoaded
                          ? () => _toggleDisableOnStartup(!_disableOnStartup)
                          : null,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                        child: Row(
                          children: [
                            Checkbox(
                              value: _disableOnStartup,
                              onChanged: _prefLoaded
                                  ? (v) => _toggleDisableOnStartup(v ?? false)
                                  : null,
                              side: const BorderSide(color: Colors.white70),
                              activeColor: const Color(0xFF00A896),
                              checkColor: Colors.white,
                            ),
                            Expanded(
                              child: Text(
                                'Больше не показывать при запуске (всегда доступно в меню «?»)',
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.85),
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        if (_currentIndex > 0) ...[
                          OutlinedButton.icon(
                            onPressed: () {
                              _pageController.previousPage(
                                duration: const Duration(milliseconds: 260),
                                curve: Curves.easeOut,
                              );
                            },
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: const BorderSide(color: Colors.white38),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 13,
                              ),
                            ),
                            icon: const Icon(Icons.arrow_back, size: 18),
                            label: const Text('Назад'),
                          ),
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: isLast
                                ? _complete
                                : () {
                                    _pageController.nextPage(
                                      duration:
                                          const Duration(milliseconds: 260),
                                      curve: Curves.easeOut,
                                    );
                                  },
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFF00A896),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 14),
                            ),
                            icon: Icon(
                              isLast
                                  ? Icons.explore_outlined
                                  : Icons.arrow_forward,
                            ),
                            label: Text(
                              isLast
                                  ? (widget.isStartupFlow
                                      ? 'Перейти к карте'
                                      : 'Вернуться к карте')
                                  : 'Далее',
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
