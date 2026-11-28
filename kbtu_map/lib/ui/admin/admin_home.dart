import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../auth/auth_service.dart';
import '../../models/campus.dart';
import '../../state/campus_controller.dart';
import 'floor_editor.dart';
import 'staff_screen.dart';
import 'users_screen.dart';

class AdminHome extends StatelessWidget {
  const AdminHome({super.key});

  void _push(BuildContext context, Widget page) {
    final c = context.read<CampusController>();
    Navigator.push(context, MaterialPageRoute(builder: (_) => ChangeNotifierProvider.value(value: c, child: page)));
  }

  Future<void> _addFloor(BuildContext context) async {
    final c = context.read<CampusController>();
    final ctrl = TextEditingController();
    final level = await showDialog<int>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Новый этаж'),
        content: TextField(
          controller: ctrl,
          keyboardType: const TextInputType.numberWithOptions(signed: true),
          decoration: const InputDecoration(labelText: 'Номер этажа (например, 6 или -1)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(d, int.tryParse(ctrl.text.trim())), child: const Text('Создать')),
        ],
      ),
    );
    if (level == null) return;
    if (c.floor(level) != null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Этаж $level уже есть')));
      }
      return;
    }
    final base = c.floors.isNotEmpty ? c.floors.first : null;
    await c.repo.saveFloor(FloorMap(
      level: level,
      title: '$level этаж',
      width: base?.width ?? 1160,
      height: base?.height ?? 1180,
      metersPerUnit: base?.metersPerUnit ?? 0.145,
    ));
  }

  Future<void> _resetSeed(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Восстановить исходные планы?'),
        content: const Text(
            'Все этажи будут заменены планами из приложения. Ваши правки на этажах пропадут. '
            'Преподаватели не удаляются, но их привязка к кабинетам может сбиться.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Заменить')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    await context.read<CampusController>().repo.importSeed();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Планы восстановлены')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<CampusController>();
    final auth = context.watch<AuthService>();
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Админ-панель')),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text('Планы этажей', style: Theme.of(context).textTheme.titleMedium),
          ),
          for (final f in c.floors)
            ListTile(
              leading: CircleAvatar(child: Text('${f.level}')),
              title: Text(f.title),
              subtitle: Text('Помещений: ${f.rooms.length} · точек маршрута: ${f.nodes.length}'),
              trailing: const Icon(Icons.edit),
              onTap: () => _push(context, FloorEditor(level: f.level)),
            ),
          ListTile(
            leading: const CircleAvatar(child: Icon(Icons.add)),
            title: const Text('Добавить этаж'),
            onTap: () => _addFloor(context),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.badge_outlined),
            title: const Text('Преподаватели и сотрудники'),
            subtitle: Text('${c.staff.length} чел. · привязка к кабинетам'),
            onTap: () => _push(context, const StaffScreen()),
          ),
          ListTile(
            leading: const Icon(Icons.manage_accounts_outlined),
            title: const Text('Пользователи и роли'),
            subtitle: Text(auth.isDemo ? 'Доступно после подключения Firebase' : 'Назначить администраторов'),
            enabled: !auth.isDemo,
            onTap: () => _push(context, const UsersScreen()),
          ),
          const Divider(),
          ListTile(
            leading: Icon(Icons.restore, color: cs.error),
            title: const Text('Восстановить исходные планы KBTU'),
            subtitle: const Text('Заменить все этажи планами из приложения'),
            onTap: () => _resetSeed(context),
          ),
        ],
      ),
    );
  }
}
