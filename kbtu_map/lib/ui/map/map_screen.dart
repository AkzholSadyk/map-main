import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../auth/auth_service.dart';
import '../../models/campus.dart';
import '../../routing/pathfinder.dart';
import '../../state/campus_controller.dart';
import '../admin/admin_home.dart';
import 'map_view.dart';
import 'search_screen.dart';

class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  final _view = MapViewController();
  int? _level;
  RoutePoint? _selected;
  RoutePoint? _from;
  RoutePoint? _to;
  List<RouteResult> _routes = [];
  int _routeIdx = 0;
  bool _panelCollapsed = false;
  int _step = 0;

  RouteResult? get _route => _routes.isEmpty ? null : _routes[_routeIdx.clamp(0, _routes.length - 1)];
  bool get _routing => _from != null && _to != null;

  @override
  void dispose() {
    _view.dispose();
    super.dispose();
  }

  void _showPlace(CampusController c, RoutePoint p) {
    setState(() {
      _selected = p;
      _level = p.level;
    });
    final s = p.shapeId == null ? null : c.floor(p.level)?.shape(p.shapeId);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (s != null) _view.focus(s.bounds);
    });
  }

  Future<RoutePoint?> _search({bool pickStart = false}) => Navigator.push<RoutePoint>(
        context,
        MaterialPageRoute(
          builder: (_) => ChangeNotifierProvider.value(
            value: context.read<CampusController>(),
            child: SearchScreen(pickStart: pickStart),
          ),
        ),
      );

  Future<void> _openSearch(CampusController c) async {
    final p = await _search();
    if (p != null && mounted) _showPlace(c, p);
  }

  Future<void> _routeTo(CampusController c, RoutePoint to) async {
    var from = _from;
    if (from == null) {
      from = await _search(pickStart: true);
      if (from == null || !mounted) return;
    }
    _build(c, from, to);
  }

  Future<void> _routeFrom(CampusController c, RoutePoint from) async {
    final to = await _search();
    if (to == null || !mounted) return;
    _build(c, from, to);
  }

  void _build(CampusController c, RoutePoint from, RoutePoint to) {
    final routes = c.routes(from, to);
    setState(() {
      _from = from;
      _to = to;
      _selected = null;
      _routes = routes;
      _routeIdx = 0;
      _step = 0;
      _panelCollapsed = false;
      _level = from.level;
    });
    if (routes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Маршрут не найден: эти места не связаны коридорами на карте. '
            'Администратор может добавить связь в редакторе.'),
      ));
      return;
    }
    _focusSegment(routes.first.segmentOn(from.level));
  }

  /// Перейти к шагу [step] маршрута [routeIdx]: переключить этаж и показать этот кусок пути.
  void _goStep(int routeIdx, int step) {
    if (routeIdx < 0 || routeIdx >= _routes.length) return;
    final segs = _routes[routeIdx].segments;
    final st = step.clamp(0, segs.length - 1);
    setState(() {
      _routeIdx = routeIdx;
      _step = st;
      _level = segs[st].level;
    });
    _focusSegment(segs[st]);
  }

  void _focusSegment(RouteSegment? s) {
    if (s == null || s.points.isEmpty) return;
    var r = Rect.fromCenter(center: s.points.first, width: 1, height: 1);
    for (final p in s.points) {
      r = r.expandToInclude(Rect.fromCenter(center: p, width: 1, height: 1));
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _view.focus(r.inflate(30), exact: true));
  }

  void _clearRoute() => setState(() {
        _from = null;
        _to = null;
        _routes = [];
      });

  void _onTap(CampusController c, FloorMap f, Offset p) {
    if (_routing) return;
    final s = f.hitShape(p);
    if (s == null) {
      setState(() => _selected = null);
      return;
    }
    setState(() => _selected = c.pointForShape(f.level, s));
  }

  void _profile(BuildContext context) {
    final auth = context.read<AuthService>();
    final c = context.read<CampusController>();
    final u = auth.user!;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: CircleAvatar(child: Text((u.name.isNotEmpty ? u.name : u.email).characters.first.toUpperCase())),
              title: Text(u.name.isEmpty ? 'Без имени' : u.name),
              subtitle: Text('${u.email}\n${u.role.label}${auth.isDemo ? ' · демо-режим' : ''}'),
              isThreeLine: true,
            ),
            if (u.isAdmin)
              ListTile(
                leading: const Icon(Icons.admin_panel_settings),
                title: const Text('Админ-панель'),
                subtitle: const Text('Планы этажей, кабинеты, преподаватели'),
                onTap: () {
                  Navigator.pop(sheet);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ChangeNotifierProvider.value(value: c, child: const AdminHome()),
                    ),
                  );
                },
              ),
            ListTile(
              leading: const Icon(Icons.logout),
              title: const Text('Выйти'),
              onTap: () {
                Navigator.pop(sheet);
                auth.signOut();
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<CampusController>();
    final cs = Theme.of(context).colorScheme;

    if (c.loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (c.floors.isEmpty) {
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(c.error ?? 'Планы этажей ещё не загружены.', textAlign: TextAlign.center),
                const SizedBox(height: 16),
                if (c.error != null)
                  FilledButton.tonal(onPressed: c.retry, child: const Text('Повторить')),
                if (context.watch<AuthService>().user?.isAdmin == true)
                  FilledButton(onPressed: c.repo.importSeed, child: const Text('Загрузить планы KBTU')),
                TextButton(onPressed: () => _profile(context), child: const Text('Профиль')),
              ]),
            ),
          ),
        ),
      );
    }

    final levels = [for (final f in c.floors) f.level];
    final level = (_level != null && levels.contains(_level)) ? _level! : (levels.contains(1) ? 1 : levels.first);
    final floor = c.floor(level)!;
    final route = _route;
    final seg = route?.segmentOn(level);
    final highlight = _routing ? (_to?.level == level ? _to?.shapeId : null) : _selected?.shapeId;

    Offset? start, end;
    if (route != null) {
      if (route.segments.first.level == level) start = route.segments.first.points.first;
      if (route.segments.last.level == level) end = route.segments.last.points.last;
    }

    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: ColoredBox(
              color: cs.surfaceContainerLow,
              child: MapView(
                key: ValueKey('map-$level'),
                floor: floor,
                controller: _view,
                overlay: MapOverlay(highlight: highlight, route: seg, startPoint: start, endPoint: end),
                onTap: (p) => _onTap(c, floor, p),
                padding: EdgeInsets.only(
                  top: MediaQuery.paddingOf(context).top + 64,
                  bottom: _routing
                      ? (_panelCollapsed ? 110 : MediaQuery.sizeOf(context).height * 0.5)
                      : _selected != null
                          ? 230
                          : 90,
                ),
              ),
            ),
          ),
          // Верх: этажи + профиль
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Row(
                children: [
                  Expanded(
                    child: _FloorSelector(
                      levels: levels,
                      current: level,
                      routeLevels: route?.levels ?? const {},
                      onSelect: (l) {
                        final i = route?.segments.indexWhere((s) => s.level == l) ?? -1;
                        if (i >= 0) {
                          _goStep(_routeIdx, i); // этаж из маршрута — сразу нужный шаг
                        } else {
                          setState(() => _level = l);
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  _RoundButton(icon: Icons.person, onTap: () => _profile(context)),
                ],
              ),
            ),
          ),
          // Низ: поиск / карточка места / маршрут
          Align(
            alignment: Alignment.bottomCenter,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  child: _routing
                      ? _RoutePanel(
                          key: const ValueKey('route'),
                          from: _from!,
                          to: _to!,
                          routes: _routes,
                          index: _routeIdx,
                          step: _step,
                          floors: c.floorMap,
                          onIndex: (i) => _goStep(i, 0),
                          onStep: (st) => _goStep(_routeIdx, st),
                          onClose: _clearRoute,
                          collapsed: _panelCollapsed,
                          onToggle: () {
                            setState(() => _panelCollapsed = !_panelCollapsed);
                            _focusSegment(_route?.segmentOn(level));
                          },
                          onChangeFrom: () async {
                            final p = await _search(pickStart: true);
                            if (p != null && mounted) _build(c, p, _to!);
                          },
                          onChangeTo: () async {
                            final p = await _search();
                            if (p != null && mounted) _build(c, _from!, p);
                          },
                          onSwap: () => _build(c, _to!, _from!),
                        )
                      : _selected != null
                          ? _PlaceCard(
                              key: ValueKey(_selected!.shapeId),
                              point: _selected!,
                              onClose: () => setState(() => _selected = null),
                              onRouteTo: () => _routeTo(c, _selected!),
                              onRouteFrom: () => _routeFrom(c, _selected!),
                            )
                          : _SearchBar(key: const ValueKey('search'), onTap: () => _openSearch(c)),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surface,
      elevation: 3,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(width: 48, height: 48, child: Icon(icon, color: cs.primary)),
      ),
    );
  }
}

class _FloorSelector extends StatelessWidget {
  const _FloorSelector({required this.levels, required this.current, required this.routeLevels, required this.onSelect});
  final List<int> levels;
  final int current;
  final Set<int> routeLevels;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surface,
      elevation: 3,
      borderRadius: BorderRadius.circular(28),
      child: SizedBox(
        height: 48,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          children: [
            for (final l in levels)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: () => onSelect(l),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    width: 44,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: l == current ? cs.primary : Colors.transparent,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Stack(
                      clipBehavior: Clip.none,
                      alignment: Alignment.center,
                      children: [
                        Text('$l',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: l == current ? cs.onPrimary : cs.onSurface,
                            )),
                        if (routeLevels.contains(l))
                          Positioned(
                            bottom: -8,
                            child: Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                color: l == current ? cs.onPrimary : cs.primary,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SearchBar extends StatelessWidget {
  const _SearchBar({super.key, required this.onTap});
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surface,
      elevation: 4,
      borderRadius: BorderRadius.circular(28),
      child: InkWell(
        borderRadius: BorderRadius.circular(28),
        onTap: onTap,
        child: SizedBox(
          height: 56,
          child: Row(children: [
            const SizedBox(width: 18),
            Icon(Icons.search, color: cs.onSurfaceVariant),
            const SizedBox(width: 12),
            Text('Аудитория, место или преподаватель',
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 16)),
          ]),
        ),
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surface,
      elevation: 6,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.5),
        child: child,
      ),
    );
  }
}

class _PlaceCard extends StatelessWidget {
  const _PlaceCard({
    super.key,
    required this.point,
    required this.onClose,
    required this.onRouteTo,
    required this.onRouteFrom,
  });
  final RoutePoint point;
  final VoidCallback onClose;
  final VoidCallback onRouteTo;
  final VoidCallback onRouteFrom;

  @override
  Widget build(BuildContext context) {
    final c = context.watch<CampusController>();
    final cs = Theme.of(context).colorScheme;
    final shape = c.floor(point.level)?.shape(point.shapeId);
    if (shape == null) return const SizedBox.shrink();
    final staff = c.staffIn(shape.id);
    return _Panel(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 14, 10, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(children: [
              CircleAvatar(
                backgroundColor: CategoryStyle.tint(shape.category).withValues(alpha: 0.2),
                child: Icon(CategoryStyle.icon(shape.category), color: CategoryStyle.tint(shape.category)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(shape.title, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                  Text('${point.level} этаж · ${shape.category.label}', style: TextStyle(color: cs.onSurfaceVariant)),
                ]),
              ),
              IconButton(onPressed: onClose, icon: const Icon(Icons.close)),
            ]),
            if (shape.description.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(shape.description),
            ],
            if (staff.isNotEmpty) ...[
              const SizedBox(height: 10),
              for (final s in staff)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(children: [
                    Icon(Icons.person, size: 18, color: cs.primary),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text([s.fullName, if (s.position.isNotEmpty) s.position].join(' — ')),
                    ),
                  ]),
                ),
            ],
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Row(children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: onRouteTo,
                    icon: const Icon(Icons.directions_walk),
                    label: const Text('Маршрут сюда'),
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: onRouteFrom,
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
                  child: const Text('Отсюда'),
                ),
              ]),
            ),
          ],
        ),
      ),
    );
  }
}

class _RoutePanel extends StatelessWidget {
  const _RoutePanel({
    super.key,
    required this.from,
    required this.to,
    required this.routes,
    required this.index,
    required this.step,
    required this.floors,
    required this.onIndex,
    required this.onStep,
    required this.onClose,
    required this.onChangeFrom,
    required this.onChangeTo,
    required this.onSwap,
    required this.collapsed,
    required this.onToggle,
  });

  final RoutePoint from;
  final RoutePoint to;
  final List<RouteResult> routes;
  final int index;
  final int step;
  final Map<int, FloorMap> floors;
  final ValueChanged<int> onIndex;
  final ValueChanged<int> onStep;
  final VoidCallback onClose;
  final VoidCallback onChangeFrom;
  final VoidCallback onChangeTo;
  final VoidCallback onSwap;
  final bool collapsed;
  final VoidCallback onToggle;

  RouteResult? _byMode(RouteMode m) {
    for (final r in routes) {
      if (r.mode == m) return r;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final route = routes.isEmpty ? null : routes[index.clamp(0, routes.length - 1)];
    final steps = route?.segments.length ?? 0;
    final st = step.clamp(0, steps == 0 ? 0 : steps - 1);

    // Блок текущего шага с кнопками Назад / Далее — виден и в свёрнутом виде.
    Widget stepCard() {
      if (route == null) return Text('Маршрут не найден', style: TextStyle(color: cs.error));
      final last = st == steps - 1;
      final seg = route.segments[st];
      return Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 8),
        decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(16)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(
              seg.exitKind == NodeKind.elevator
                  ? Icons.elevator
                  : seg.exitKind == NodeKind.stairs
                      ? Icons.stairs
                      : Icons.flag,
              color: cs.onPrimaryContainer,
              size: 20,
            ),
            const SizedBox(width: 6),
            Text('Шаг ${st + 1} из $steps · ${seg.level} этаж',
                style: TextStyle(color: cs.onPrimaryContainer, fontWeight: FontWeight.w700)),
          ]),
          const SizedBox(height: 6),
          Text(route.stepText(st, floors, to.title),
              style: TextStyle(color: cs.onPrimaryContainer, fontSize: 15)),
          const SizedBox(height: 6),
          Row(children: [
            TextButton.icon(
              onPressed: st > 0 ? () => onStep(st - 1) : null,
              icon: const Icon(Icons.arrow_back),
              label: const Text('Назад'),
            ),
            const Spacer(),
            FilledButton.icon(
              onPressed: last ? onClose : () => onStep(st + 1),
              icon: Icon(last ? Icons.check : Icons.arrow_forward),
              label: Text(last ? 'Я на месте' : 'Далее'),
              iconAlignment: IconAlignment.end,
            ),
          ]),
        ]),
      );
    }

    // Две кнопки рядом: по лестнице (быстрее) и на лифте.
    Widget option(RouteMode mode, IconData icon) {
      final r = _byMode(mode);
      final selected = r != null && route == r;
      return Expanded(
        child: InkWell(
          onTap: r == null ? null : () => onIndex(routes.indexOf(r)),
          borderRadius: BorderRadius.circular(16),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            decoration: BoxDecoration(
              color: selected ? cs.primaryContainer : cs.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: selected ? cs.primary : Colors.transparent, width: 1.5),
            ),
            child: Row(children: [
              Icon(icon, color: r == null ? cs.outline : cs.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(mode.label,
                      style: TextStyle(fontWeight: FontWeight.w700, color: r == null ? cs.outline : null)),
                  Text(
                    r == null ? 'нет лифта' : '${r.minutes} мин',
                    style: TextStyle(color: r == null ? cs.outline : cs.onSurfaceVariant, fontSize: 13),
                  ),
                ]),
              ),
            ]),
          ),
        ),
      );
    }

    if (collapsed) {
      return _Panel(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 10),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Expanded(
                child: Text('${route?.minutes ?? '–'} мин · ${to.short}',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              ),
              IconButton(onPressed: onToggle, icon: const Icon(Icons.expand_less)),
              IconButton(onPressed: onClose, icon: const Icon(Icons.close)),
            ]),
            stepCard(),
          ]),
        ),
      );
    }

    Widget endpoint(String letter, Color color, RoutePoint p, VoidCallback onTap) => InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [
              CircleAvatar(
                radius: 12,
                backgroundColor: color,
                child: Text(letter,
                    style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800)),
              ),
              const SizedBox(width: 10),
              Expanded(child: Text('${p.title} · ${p.level} эт.', overflow: TextOverflow.ellipsis)),
              Icon(Icons.edit, size: 16, color: cs.outline),
            ]),
          ),
        );

    return _Panel(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 12, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(children: [
              Text('Как дойти',
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
              const Spacer(),
              IconButton(tooltip: 'Поменять местами', onPressed: onSwap, icon: const Icon(Icons.swap_vert)),
              IconButton(tooltip: 'Свернуть', onPressed: onToggle, icon: const Icon(Icons.expand_more)),
              IconButton(onPressed: onClose, icon: const Icon(Icons.close)),
            ]),
            endpoint('A', const Color(0xFF2E9D57), from, onChangeFrom),
            endpoint('Б', cs.primary, to, onChangeTo),
            const SizedBox(height: 8),
            if (from.level != to.level) ...[
              Row(children: [
                option(RouteMode.stairs, Icons.stairs),
                const SizedBox(width: 8),
                option(RouteMode.elevator, Icons.elevator),
              ]),
              const SizedBox(height: 8),
            ] else if (route != null) ...[
              Text('${from.level} этаж · ~${route.meters.round()} м · ${route.minutes} мин',
                  style: TextStyle(color: cs.onSurfaceVariant)),
              const SizedBox(height: 8),
            ],
            stepCard(),
          ],
        ),
      ),
    );
  }
}
