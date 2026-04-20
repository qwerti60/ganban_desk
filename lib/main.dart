import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

void main() {
  runApp(const KanbanDeskApp());
}

class KanbanDeskApp extends StatelessWidget {
  const KanbanDeskApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'KPI Drive Kanban',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF2A5D9F),
          brightness: Brightness.light,
        ),
        scaffoldBackgroundColor: const Color(0xFFF2F5FA),
        useMaterial3: true,
      ),
      home: const KanbanBoardPage(),
    );
  }
}

class KanbanBoardPage extends StatefulWidget {
  const KanbanBoardPage({super.key});

  @override
  State<KanbanBoardPage> createState() => _KanbanBoardPageState();
}

class _KanbanBoardPageState extends State<KanbanBoardPage> {
  final KanbanApi _api = const KanbanApi();
  final List<KanbanTask> _tasks = <KanbanTask>[];

  bool _isLoading = true;
  bool _isSaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_loadTasks());
  }

  Future<void> _loadTasks() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final List<KanbanTask> tasks = await _api.fetchTasks();
      tasks.sort((KanbanTask a, KanbanTask b) {
        final int byParent = a.parentId.compareTo(b.parentId);
        if (byParent != 0) {
          return byParent;
        }
        return a.order.compareTo(b.order);
      });

      if (!mounted) {
        return;
      }
      setState(() {
        _tasks
          ..clear()
          ..addAll(tasks);
      });
    } catch (e) {
      if (!mounted) {
        return;
      }
      final String errorText = e.toString();
      final bool isCorsOnWeb = kIsWeb && errorText.contains('Failed to fetch');
      setState(() {
        _error = isCorsOnWeb
            ? 'Браузер заблокировал запрос к API (CORS). '
                'Запустите приложение не в Chrome: flutter run -d macos'
            : 'Не удалось получить задачи: $e';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _handleDrop(_DragPayload payload, int newParentId, int insertAt) async {
    if (_isSaving) {
      _showSnack('Подождите, прошлое изменение еще сохраняется.');
      return;
    }

    final List<KanbanTask> before = _tasks.map((KanbanTask t) => t.copy()).toList();
    _moveTaskLocal(payload.taskId, newParentId, insertAt);

    final KanbanTask? moved = _tasks.where((KanbanTask t) => t.id == payload.taskId).firstOrNull;
    if (moved == null) {
      _tasks
        ..clear()
        ..addAll(before);
      return;
    }

    setState(() {
      _isSaving = true;
    });

    try {
      await _api.saveTaskPosition(task: moved);
      _showSnack('Изменения сохранены');
    } catch (e) {
      if (!mounted) {
        return;
      }
      setState(() {
        _tasks
          ..clear()
          ..addAll(before);
      });
      _showSnack('Не удалось сохранить: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  void _moveTaskLocal(int taskId, int newParentId, int insertAt) {
    final KanbanTask? moving = _tasks.where((KanbanTask t) => t.id == taskId).firstOrNull;
    if (moving == null) {
      return;
    }

    _tasks.removeWhere((KanbanTask t) => t.id == taskId);
    final List<KanbanTask> targetColumn =
        _tasks.where((KanbanTask t) => t.parentId == newParentId).toList()
          ..sort((KanbanTask a, KanbanTask b) => a.order.compareTo(b.order));

    final int boundedInsertAt = insertAt.clamp(0, targetColumn.length);
    final KanbanTask moved = moving.copy(parentId: newParentId);
    targetColumn.insert(boundedInsertAt, moved);

    for (int i = 0; i < targetColumn.length; i++) {
      targetColumn[i] = targetColumn[i].copy(order: i + 1);
    }

    final List<KanbanTask> sourceColumn =
        _tasks.where((KanbanTask t) => t.parentId == moving.parentId).toList()
          ..sort((KanbanTask a, KanbanTask b) => a.order.compareTo(b.order));
    for (int i = 0; i < sourceColumn.length; i++) {
      sourceColumn[i] = sourceColumn[i].copy(order: i + 1);
    }

    _tasks.removeWhere((KanbanTask t) =>
        t.parentId == moving.parentId || t.parentId == newParentId);
    _tasks.addAll(sourceColumn);
    _tasks.addAll(targetColumn);
    _tasks.sort((KanbanTask a, KanbanTask b) {
      final int byParent = a.parentId.compareTo(b.parentId);
      if (byParent != 0) {
        return byParent;
      }
      return a.order.compareTo(b.order);
    });

    setState(() {});
  }

  void _showSnack(String text) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final List<int> parentIds =
        _tasks.map((KanbanTask e) => e.parentId).toSet().toList()..sort();
    final Map<int, String> taskNamesById = <int, String>{
      for (final KanbanTask task in _tasks) task.id: task.name,
    };

    return Scaffold(
      appBar: AppBar(
        title: const Text('KPI Drive Kanban'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Обновить',
            onPressed: _isLoading ? null : _loadTasks,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.red),
                        ),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: _loadTasks,
                          child: const Text('Повторить'),
                        ),
                      ],
                    ),
                  ),
                )
              : parentIds.isEmpty
                  ? const Center(child: Text('Нет задач для отображения'))
                  : Stack(
                      children: <Widget>[
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: parentIds.length,
                            separatorBuilder: (BuildContext context, int index) =>
                                const SizedBox(width: 12),
                            itemBuilder: (BuildContext context, int index) {
                              final int parentId = parentIds[index];
                              final List<KanbanTask> tasks = _tasks
                                  .where((KanbanTask t) => t.parentId == parentId)
                                  .toList()
                                ..sort((KanbanTask a, KanbanTask b) =>
                                    a.order.compareTo(b.order));
                              final String columnTitle =
                                  taskNamesById[parentId] ?? 'Папка';
                              return _KanbanColumn(
                                title: columnTitle,
                                parentId: parentId,
                                tasks: tasks,
                                onDrop: _handleDrop,
                              );
                            },
                          ),
                        ),
                        if (_isSaving)
                          Container(
                            color: Colors.black.withValues(alpha: 0.1),
                            alignment: Alignment.topCenter,
                            padding: const EdgeInsets.only(top: 8),
                            child: const LinearProgressIndicator(minHeight: 4),
                          ),
                      ],
                    ),
    );
  }
}

class _KanbanColumn extends StatelessWidget {
  const _KanbanColumn({
    required this.title,
    required this.parentId,
    required this.tasks,
    required this.onDrop,
  });

  final String title;
  final int parentId;
  final List<KanbanTask> tasks;
  final Future<void> Function(_DragPayload payload, int parentId, int insertAt) onDrop;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 320,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFD9E2F2)),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x12000000),
            blurRadius: 10,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        children: <Widget>[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: const BoxDecoration(
              color: Color(0xFFEAF2FF),
              borderRadius: BorderRadius.vertical(top: Radius.circular(15)),
            ),
            child: Text(
              '$title (${tasks.length})',
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: Color(0xFF183B6B),
              ),
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: tasks.length + 1,
              itemBuilder: (BuildContext context, int index) {
                if (index == tasks.length) {
                  return _DropZone(
                    onAccept: (_DragPayload payload) => onDrop(payload, parentId, tasks.length),
                  );
                }

                final KanbanTask task = tasks[index];
                return Column(
                  children: <Widget>[
                    _DropZone(
                      onAccept: (_DragPayload payload) => onDrop(payload, parentId, index),
                    ),
                    _TaskCard(task: task),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _TaskCard extends StatelessWidget {
  const _TaskCard({required this.task});

  final KanbanTask task;

  @override
  Widget build(BuildContext context) {
    final _DragPayload payload = _DragPayload(taskId: task.id);

    return LongPressDraggable<_DragPayload>(
      data: payload,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: Material(
        color: Colors.transparent,
        child: SizedBox(
          width: 290,
          child: _TaskCardBody(task: task, dragging: true),
        ),
      ),
      childWhenDragging: Opacity(
        opacity: 0.35,
        child: _TaskCardBody(task: task),
      ),
      child: _TaskCardBody(task: task),
    );
  }
}

class _TaskCardBody extends StatelessWidget {
  const _TaskCardBody({required this.task, this.dragging = false});

  final KanbanTask task;
  final bool dragging;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: dragging ? const Color(0xFFDDEBFF) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFC8D5EB)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            task.name,
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              color: Color(0xFF203A5B),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: <Widget>[
              _Tag(text: 'ID: ${task.id}'),
              _Tag(text: 'Порядок: ${task.order}'),
            ],
          ),
        ],
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFFF2F6FF),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        text,
        style: const TextStyle(fontSize: 12, color: Color(0xFF445B7B)),
      ),
    );
  }
}

class _DropZone extends StatelessWidget {
  const _DropZone({required this.onAccept});

  final Future<void> Function(_DragPayload payload) onAccept;

  @override
  Widget build(BuildContext context) {
    return DragTarget<_DragPayload>(
      onWillAcceptWithDetails: (DragTargetDetails<_DragPayload> details) => true,
      onAcceptWithDetails: (DragTargetDetails<_DragPayload> details) {
        unawaited(onAccept(details.data));
      },
      builder: (BuildContext context, List<_DragPayload?> candidateData, List<dynamic> rejectedData) {
        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: candidateData.isNotEmpty ? 34 : 12,
          margin: const EdgeInsets.only(bottom: 4),
          decoration: BoxDecoration(
            color: candidateData.isNotEmpty
                ? const Color(0x443A7BDB)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
        );
      },
    );
  }
}

class _DragPayload {
  const _DragPayload({required this.taskId});

  final int taskId;
}

class KanbanTask {
  KanbanTask({
    required this.id,
    required this.parentId,
    required this.name,
    required this.order,
  });

  factory KanbanTask.fromJson(Map<String, dynamic> json) {
    return KanbanTask(
      id: _asInt(json['indicator_to_mo_id']),
      parentId: _asInt(json['parent_id']),
      name: (json['name'] ?? '').toString().trim().isEmpty
          ? 'Без названия'
          : json['name'].toString().trim(),
      order: _asInt(json['order'], fallback: 9999),
    );
  }

  final int id;
  final int parentId;
  final String name;
  final int order;

  KanbanTask copy({
    int? id,
    int? parentId,
    String? name,
    int? order,
  }) {
    return KanbanTask(
      id: id ?? this.id,
      parentId: parentId ?? this.parentId,
      name: name ?? this.name,
      order: order ?? this.order,
    );
  }
}

class KanbanApi {
  const KanbanApi();

  static const String _token = '5c3964b8e3ee4755f2cc0febb851e2f8';
  static const String _authUserId = '40';
  static const String _getUrl =
      'https://api.dev.kpi-drive.ru/_api/indicators/get_mo_indicators';
  static const String _saveUrl =
      'https://api.dev.kpi-drive.ru/_api/indicators/save_indicator_instance_field';

  Future<List<KanbanTask>> fetchTasks() async {
    final Uri uri = Uri.parse(_getUrl);

    final http.MultipartRequest request = http.MultipartRequest('POST', uri)
      ..headers['Authorization'] = 'Bearer $_token'
      ..fields['period_start'] = '2026-04-01'
      ..fields['period_end'] = '2026-04-30'
      ..fields['period_key'] = 'month'
      ..fields['requested_mo_id'] = '42'
      ..fields['behaviour_key'] = 'task,kpi_task'
      ..fields['with_result'] = 'false'
      ..fields['response_fields'] = 'name,indicator_to_mo_id,parent_id,order'
      ..fields['auth_user_id'] = _authUserId;

    final http.StreamedResponse streamed = await request.send();
    final String body = await streamed.stream.bytesToString();

    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      throw Exception('HTTP ${streamed.statusCode}: $body');
    }

    final dynamic decoded = jsonDecode(body);
    final List<dynamic> rawList = _extractList(decoded);
    final List<KanbanTask> parsed = <KanbanTask>[];
    for (final dynamic item in rawList) {
      if (item is Map<String, dynamic>) {
        try {
          parsed.add(KanbanTask.fromJson(item));
        } catch (_) {
          continue;
        }
      }
    }
    return parsed;
  }

  Future<void> saveTaskPosition({required KanbanTask task}) async {
    final Uri uri = Uri.parse(_saveUrl);

    final Map<String, String> common = <String, String>{
      'period_start': '2025-09-01',
      'period_end': '2025-09-30',
      'period_key': 'month',
      'indicator_to_mo_id': task.id.toString(),
      'auth_user_id': _authUserId,
    };

    final String body = <String>[
      ...common.entries.map((MapEntry<String, String> e) =>
          '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}'),
      'field_name=parent_id',
      'field_value=${Uri.encodeQueryComponent(task.parentId.toString())}',
      'field_name=order',
      'field_value=${Uri.encodeQueryComponent(task.order.toString())}',
    ].join('&');

    final http.Response response = await http.post(
      uri,
      headers: <String, String>{
        'Authorization': 'Bearer $_token',
        'Content-Type': 'application/x-www-form-urlencoded',
      },
      body: body,
    );

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('HTTP ${response.statusCode}: ${response.body}');
    }
  }

  List<dynamic> _extractList(dynamic source) {
    if (source is List<dynamic>) {
      return source;
    }
    if (source is Map<String, dynamic>) {
      final dynamic data = source['DATA'] ?? source['data'];
      if (data is Map<String, dynamic>) {
        final dynamic rows = data['rows'];
        if (rows is List<dynamic>) {
          return rows;
        }
      }
      const List<String> preferredKeys = <String>[
        'DATA',
        'data',
        'result',
        'response',
        'items',
      ];
      for (final String key in preferredKeys) {
        final dynamic value = source[key];
        if (value is List<dynamic>) {
          return value;
        }
      }
      for (final dynamic value in source.values) {
        if (value is List<dynamic>) {
          return value;
        }
      }
    }
    return const <dynamic>[];
  }
}

int _asInt(dynamic value, {int fallback = 0}) {
  if (value is int) {
    return value;
  }
  if (value is String) {
    return int.tryParse(value) ?? fallback;
  }
  if (value is num) {
    return value.toInt();
  }
  return fallback;
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
