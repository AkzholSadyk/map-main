import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../../models/campus.dart';
import '../../search/campus_search.dart';
import '../../state/campus_controller.dart';

/// Кабинет для выпадающих списков: «301 · Деканат ФИТ · 3 этаж».
class RoomOption {
  RoomOption(this.level, this.shape);
  final int level;
  final MapShape shape;
  String get label => '${shape.title} · $level этаж';
}

List<RoomOption> allRooms(CampusController c) => [
      for (final f in c.floors)
        for (final s in f.rooms) RoomOption(f.level, s),
    ];

class StaffScreen extends StatefulWidget {
  const StaffScreen({super.key});

  @override
  State<StaffScreen> createState() => _StaffScreenState();
}

class _StaffScreenState extends State<StaffScreen> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final c = context.watch<CampusController>();
    final rooms = {for (final r in allRooms(c)) r.shape.id: r};
    final q = normalize(_q);
    final list = c.staff
        .where((s) => q.isEmpty || normalize('${s.fullName} ${s.department} ${s.position}').contains(q))
        .toList()
      ..sort((a, b) => a.fullName.compareTo(b.fullName));
    return Scaffold(
      appBar: AppBar(title: const Text('Преподаватели и сотрудники')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => editStaff(context, null),
        icon: const Icon(Icons.person_add),
        label: const Text('Добавить'),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'ФИО, кафедра, должность'),
            onChanged: (v) => setState(() => _q = v),
          ),
        ),
        if (list.isEmpty)
          const Expanded(
            child: Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('Пока никого нет. Добавьте преподавателя и укажите его кабинет — '
                    'тогда его можно будет найти по фамилии на карте.', textAlign: TextAlign.center),
              ),
            ),
          )
        else
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.only(bottom: 90),
              itemCount: list.length,
              itemBuilder: (context, i) {
                final s = list[i];
                final room = rooms[s.roomId];
                return ListTile(
                  leading: const CircleAvatar(child: Icon(Icons.person)),
                  title: Text(s.fullName),
                  subtitle: Text([
                    if (s.position.isNotEmpty) s.position,
                    if (s.department.isNotEmpty) s.department,
                    room?.label ?? 'кабинет не указан',
                  ].join(' · ')),
                  onTap: () => editStaff(context, s),
                );
              },
            ),
          ),
      ]),
    );
  }
}

/// Диалог добавления/редактирования сотрудника. [presetRoom] — сразу привязать к кабинету.
Future<void> editStaff(BuildContext context, Staff? staff, {RoomOption? presetRoom}) async {
  final c = context.read<CampusController>();
  final rooms = allRooms(c);
  final name = TextEditingController(text: staff?.fullName ?? '');
  final position = TextEditingController(text: staff?.position ?? '');
  final dept = TextEditingController(text: staff?.department ?? '');
  final email = TextEditingController(text: staff?.email ?? '');
  RoomOption? room = presetRoom ??
      (staff?.roomId == null
          ? null
          : rooms.where((r) => r.shape.id == staff!.roomId).firstOrNull);

  final result = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheet) => StatefulBuilder(
      builder: (sheet, setSt) => Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.viewInsetsOf(sheet).bottom + 16),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(staff == null ? 'Новый сотрудник' : 'Сотрудник', style: Theme.of(sheet).textTheme.titleLarge),
            const SizedBox(height: 12),
            TextField(
                controller: name,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'ФИО *')),
            const SizedBox(height: 10),
            TextField(
                controller: position,
                decoration: const InputDecoration(labelText: 'Должность', hintText: 'Профессор, декан, лектор…')),
            const SizedBox(height: 10),
            TextField(
                controller: dept,
                decoration: const InputDecoration(labelText: 'Школа / кафедра', hintText: 'Школа ИТ и инженерии')),
            const SizedBox(height: 10),
            TextField(
                controller: email,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'Почта')),
            const SizedBox(height: 10),
            Autocomplete<RoomOption>(
              initialValue: TextEditingValue(text: room?.label ?? ''),
              displayStringForOption: (o) => o.label,
              optionsBuilder: (v) {
                final q = normalize(v.text);
                if (q.isEmpty) return const Iterable<RoomOption>.empty();
                return rooms.where((r) => normalize('${r.shape.number} ${r.shape.name}').contains(q)).take(30);
              },
              onSelected: (o) => setSt(() => room = o),
              fieldViewBuilder: (ctx, ctrl, focus, submit) => TextField(
                controller: ctrl,
                focusNode: focus,
                decoration: InputDecoration(
                  labelText: 'Кабинет (номер или название)',
                  suffixIcon: room == null
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.clear),
                          onPressed: () => setSt(() {
                            room = null;
                            ctrl.clear();
                          }),
                        ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(children: [
              if (staff != null)
                TextButton.icon(
                  onPressed: () => Navigator.pop(sheet, 'delete'),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Удалить'),
                  style: TextButton.styleFrom(foregroundColor: Theme.of(sheet).colorScheme.error),
                ),
              const Spacer(),
              FilledButton(
                onPressed: () {
                  if (name.text.trim().isEmpty) return;
                  Navigator.pop(sheet, 'save');
                },
                child: const Text('Сохранить'),
              ),
            ]),
          ]),
        ),
      ),
    ),
  );

  if (result == 'delete' && staff != null) {
    await c.repo.deleteStaff(staff.id);
  } else if (result == 'save') {
    await c.repo.saveStaff(Staff(
      id: staff?.id ?? const Uuid().v4(),
      fullName: name.text.trim(),
      position: position.text.trim(),
      department: dept.text.trim(),
      email: email.text.trim(),
      level: room?.level,
      roomId: room?.shape.id,
    ));
  }
}
