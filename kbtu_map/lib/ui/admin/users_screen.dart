import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../auth/auth_service.dart';

/// Список пользователей и назначение администраторов (только с Firebase).
class UsersScreen extends StatefulWidget {
  const UsersScreen({super.key});

  @override
  State<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends State<UsersScreen> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final me = context.watch<AuthService>().user;
    final users = FirebaseFirestore.instance.collection('users');
    return Scaffold(
      appBar: AppBar(title: const Text('Пользователи и роли')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Поиск по почте или имени'),
            onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
          ),
        ),
        Expanded(
          child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: users.snapshots(),
            builder: (context, snap) {
              if (snap.hasError) return Center(child: Text('Ошибка: ${snap.error}'));
              if (!snap.hasData) return const Center(child: CircularProgressIndicator());
              final docs = snap.data!.docs.where((d) {
                final e = '${d['email'] ?? ''} ${d['name'] ?? ''}'.toLowerCase();
                return _q.isEmpty || e.contains(_q);
              }).toList()
                ..sort((a, b) => '${a['email']}'.compareTo('${b['email']}'));
              return ListView.builder(
                itemCount: docs.length,
                itemBuilder: (context, i) {
                  final d = docs[i];
                  final isAdmin = d.data()['role'] == 'admin';
                  final isMe = d.id == me?.uid;
                  return SwitchListTile(
                    title: Text('${d.data()['name'] ?? ''}'.isEmpty ? '${d['email']}' : '${d['name']}'),
                    subtitle: Text('${d['email']} · ${isAdmin ? 'администратор' : 'пользователь'}'),
                    value: isAdmin,
                    // себя разжаловать нельзя, чтобы не остаться без админов
                    onChanged: isMe ? null : (v) => d.reference.update({'role': v ? 'admin' : 'student'}),
                  );
                },
              );
            },
          ),
        ),
      ]),
    );
  }
}
