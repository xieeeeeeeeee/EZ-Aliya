/// Local, user-visible activity only. Never contains model reasoning or payloads.
class RunLog {
  final DateTime startedAt;
  final List<String> steps = [];
  int _toolCount = 0;
  String _status = 'running';
  int? _finishedElapsedMs;

  RunLog({DateTime? startedAt}) : startedAt = startedAt ?? DateTime.now();

  int get toolCount => _toolCount;
  String get status => _status;
  int get elapsedMs =>
      _finishedElapsedMs ??
      DateTime.now().difference(startedAt).inMilliseconds.clamp(0, 2147483647);

  void stage(String label) {
    if (_status != 'running') return;
    final trimmed = label.trim();
    final safe = trimmed.length > 160 ? trimmed.substring(0, 160) : trimmed;
    if (safe.isEmpty || (steps.isNotEmpty && steps.last == safe)) return;
    steps.add(safe);
    if (steps.length > 40) steps.removeRange(0, steps.length - 40);
  }

  void addTool(String label) {
    if (_status != 'running') return;
    _toolCount++;
    stage(label);
  }

  void finish({String status = 'completed'}) {
    if (_status != 'running') return;
    _finishedElapsedMs = elapsedMs;
    _status = const ['completed', 'failed', 'stopped'].contains(status)
        ? status
        : 'completed';
  }

  Map<String, dynamic> toJson() => {
    'startedAt': startedAt.toIso8601String(),
    'steps': steps.take(40).toList(),
    'toolCount': _toolCount,
    'status': _status,
    'elapsedMs': elapsedMs,
  };

  factory RunLog.fromJson(Map<String, dynamic> json) {
    final started = json['startedAt'];
    final run = RunLog(
      startedAt: started is String ? DateTime.tryParse(started) : null,
    );
    final labels = json['steps'];
    if (labels is List) {
      for (final label in labels.take(40)) {
        if (label is String) run.stage(label);
      }
    }
    final count = json['toolCount'];
    run._toolCount = count is int ? count.clamp(0, 2147483647) : 0;
    final elapsed = json['elapsedMs'];
    run._finishedElapsedMs = elapsed is int ? elapsed.clamp(0, 2147483647) : 0;
    final status = json['status'];
    // A persisted in-flight request cannot keep running after app restart.
    run._status = const ['completed', 'failed', 'stopped'].contains(status)
        ? status as String
        : 'stopped';
    return run;
  }
}
