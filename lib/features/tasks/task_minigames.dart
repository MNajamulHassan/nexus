import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../core/audio/sound_service.dart';

/// A task colour, with a shape so it works without telling colours apart.
class TaskSwatch {
  const TaskSwatch(this.color, this.icon, this.label);

  final Color color;
  final IconData icon;
  final String label;
}

const taskSwatches = [
  TaskSwatch(NexusTheme.taskRed, Icons.circle, 'Red circle'),
  TaskSwatch(NexusTheme.you, Icons.square_rounded, 'Blue square'),
  TaskSwatch(NexusTheme.task, Icons.change_history_rounded, 'Yellow triangle'),
  TaskSwatch(NexusTheme.hider, Icons.star_rounded, 'Purple star'),
];

/// Opens the minigame for a task [kind] ('wires' or 'sort') over the map.
/// Returns true once it is solved, false if the hider backs out.
/// Setting [cancel] to true closes it unsolved (the hider left the zone).
Future<bool> showTaskMinigame(
  BuildContext context,
  String kind, {
  ValueListenable<bool>? cancel,
}) async {
  final solved = await showGeneralDialog<bool>(
    context: context,
    barrierDismissible: false,
    barrierColor: NexusTheme.textPrimary.withValues(alpha: 0.55),
    pageBuilder: (context, _, _) {
      final sheet = TaskMinigameSheet(kind: kind);
      if (cancel == null) {
        return sheet;
      }
      return ValueListenableBuilder<bool>(
        valueListenable: cancel,
        builder: (context, cancelled, child) {
          if (cancelled) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (context.mounted && ModalRoute.of(context)!.isCurrent) {
                Navigator.of(context).pop(false);
              }
            });
          }
          return child!;
        },
        child: sheet,
      );
    },
  );
  return solved ?? false;
}

class TaskMinigameSheet extends StatelessWidget {
  const TaskMinigameSheet({super.key, required this.kind, this.random});

  final String kind;

  /// Fixed in tests so the puzzle layout is known.
  final math.Random? random;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final isWires = kind == 'wires';
    void solved() => Navigator.of(context).pop(true);

    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Material(
              color: NexusTheme.background,
              borderRadius: BorderRadius.circular(32),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      isWires ? 'Fix the wiring' : 'Sort the colours',
                      style: text.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      isWires
                          ? 'Drag each wire to the same colour on the right.'
                          : 'Tap the bin that matches the chip on top.',
                      style: text.bodyMedium,
                    ),
                    const SizedBox(height: 16),
                    if (isWires)
                      WiresGame(onSolved: solved, random: random)
                    else
                      SortGame(onSolved: solved, random: random),
                    const SizedBox(height: 16),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      child: const Text('Leave task'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Four wires on the left, their ends shuffled on the right; connect each.
class WiresGame extends StatefulWidget {
  const WiresGame({super.key, required this.onSolved, this.random});

  final VoidCallback onSolved;
  final math.Random? random;

  @override
  State<WiresGame> createState() => _WiresGameState();
}

class _WiresGameState extends State<WiresGame> {
  static const _height = 280.0;
  static const _hit = 36.0;

  late final List<int> _right = List.generate(taskSwatches.length, (i) => i)
    ..shuffle(widget.random ?? math.Random());

  /// Left wire index -> right row it is plugged into.
  final _connected = <int, int>{};
  int? _dragFrom;
  Offset? _dragAt;
  bool _miss = false;

  double _rowY(int row) => (row + 0.5) * _height / taskSwatches.length;

  int? _nodeAt(Offset p, double x) {
    for (var row = 0; row < taskSwatches.length; row++) {
      if ((p - Offset(x, _rowY(row))).distance <= _hit) {
        return row;
      }
    }
    return null;
  }

  void _start(Offset p) {
    final row = _nodeAt(p, _WiresPainter.inset);
    if (row != null && !_connected.containsKey(row)) {
      setState(() {
        _dragFrom = row;
        _dragAt = p;
      });
    }
  }

  void _finish(Offset p, double width) {
    final from = _dragFrom;
    final to = _nodeAt(p, width - _WiresPainter.inset);
    setState(() {
      _dragAt = null;
      // A tap on a left node keeps it selected for a tap on the right.
      if (from == null || to == null) {
        return;
      }
      _dragFrom = null;
      _miss = _right[to] != from;
      if (!_miss) {
        _connected[from] = to;
        SoundService.instance.play(Sfx.tap);
      }
    });
    if (_connected.length == taskSwatches.length) {
      widget.onSolved();
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              label:
                  'Wiring puzzle, ${_connected.length} of '
                  '${taskSwatches.length} wires connected',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (d) => _start(d.localPosition),
                onPanUpdate: (d) => setState(() => _dragAt = d.localPosition),
                onPanEnd: (_) => _finish(_dragAt ?? Offset.zero, width),
                onTapUp: (d) {
                  final onRight =
                      _nodeAt(d.localPosition, width - _WiresPainter.inset) !=
                      null;
                  if (_dragFrom != null && onRight) {
                    _finish(d.localPosition, width);
                  } else {
                    _start(d.localPosition);
                  }
                },
                child: CustomPaint(
                  size: Size(width, _height),
                  painter: _WiresPainter(
                    right: _right,
                    connected: Map.of(_connected),
                    dragFrom: _dragFrom,
                    dragAt: _dragAt,
                    rowY: _rowY,
                  ),
                ),
              ),
            ),
            SizedBox(
              height: 24,
              child: _miss
                  ? Text(
                      'Wrong colour, try another',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: NexusTheme.danger),
                    )
                  : null,
            ),
          ],
        );
      },
    );
  }
}

class _WiresPainter extends CustomPainter {
  _WiresPainter({
    required this.right,
    required this.connected,
    required this.dragFrom,
    required this.dragAt,
    required this.rowY,
  });

  static const inset = 28.0;

  final List<int> right;
  final Map<int, int> connected;
  final int? dragFrom;
  final Offset? dragAt;
  final double Function(int) rowY;

  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint()..color = NexusTheme.textPrimary;
    Paint wire(Color c) => Paint()
      ..color = c
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round;

    connected.forEach((from, to) {
      canvas.drawLine(
        Offset(inset, rowY(from)),
        Offset(size.width - inset, rowY(to)),
        wire(taskSwatches[from].color),
      );
    });
    if (dragFrom case final from?) {
      canvas.drawLine(
        Offset(inset, rowY(from)),
        dragAt ?? Offset(inset, rowY(from)),
        wire(taskSwatches[from].color),
      );
    }
    for (var row = 0; row < taskSwatches.length; row++) {
      _node(
        canvas,
        Offset(inset, rowY(row)),
        taskSwatches[row],
        ink,
        selected: row == dragFrom,
      );
      _node(
        canvas,
        Offset(size.width - inset, rowY(row)),
        taskSwatches[right[row]],
        ink,
      );
    }
  }

  void _node(
    Canvas canvas,
    Offset c,
    TaskSwatch s,
    Paint ink, {
    bool selected = false,
  }) {
    canvas.drawCircle(c, selected ? 24 : 21, ink);
    canvas.drawCircle(c, 18, Paint()..color = s.color);
    final icon = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(s.icon.codePoint),
        style: TextStyle(
          fontFamily: s.icon.fontFamily,
          package: s.icon.fontPackage,
          fontSize: 18,
          color: NexusTheme.textPrimary,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    icon.paint(canvas, c - Offset(icon.width / 2, icon.height / 2));
  }

  @override
  bool shouldRepaint(_WiresPainter old) => true;
}

/// Eight chips drop one at a time; tap the bin of the same colour.
class SortGame extends StatefulWidget {
  const SortGame({super.key, required this.onSolved, this.random});

  final VoidCallback onSolved;
  final math.Random? random;

  @override
  State<SortGame> createState() => _SortGameState();
}

class _SortGameState extends State<SortGame> {
  static const _chips = 8;
  static const _bins = 3;

  late final List<int> _queue = () {
    final r = widget.random ?? math.Random();
    return List.generate(_chips, (_) => r.nextInt(_bins));
  }();
  int _done = 0;
  bool _miss = false;

  void _drop(int bin) {
    if (_done >= _chips) {
      return;
    }
    if (_queue[_done] != bin) {
      setState(() => _miss = true);
      return;
    }
    SoundService.instance.play(Sfx.tap);
    setState(() {
      _done++;
      _miss = false;
    });
    if (_done == _chips) {
      widget.onSolved();
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final current = _done < _chips ? taskSwatches[_queue[_done]] : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '$_done of $_chips sorted',
          textAlign: TextAlign.center,
          style: text.labelLarge,
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 96,
          child: Center(
            child: current == null
                ? const Icon(Icons.check_circle, size: 72)
                : Semantics(
                    label: 'Chip: ${current.label}',
                    child: Container(
                      width: 88,
                      height: 88,
                      decoration: BoxDecoration(
                        color: current.color,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: _miss
                              ? NexusTheme.danger
                              : NexusTheme.textPrimary,
                          width: _miss ? 5 : 3,
                        ),
                      ),
                      child: Icon(
                        current.icon,
                        size: 40,
                        color: NexusTheme.textPrimary,
                      ),
                    ),
                  ),
          ),
        ),
        SizedBox(
          height: 24,
          child: _miss
              ? Text(
                  'Wrong bin, try another',
                  textAlign: TextAlign.center,
                  style: text.bodySmall?.copyWith(color: NexusTheme.danger),
                )
              : null,
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            for (var bin = 0; bin < _bins; bin++) ...[
              if (bin > 0) const SizedBox(width: 12),
              Expanded(
                child: Semantics(
                  button: true,
                  label: '${taskSwatches[bin].label} bin',
                  child: InkWell(
                    key: ValueKey('sort-bin-$bin'),
                    onTap: () => _drop(bin),
                    borderRadius: BorderRadius.circular(18),
                    child: Container(
                      height: 96,
                      decoration: BoxDecoration(
                        color: taskSwatches[bin].color,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: NexusTheme.textPrimary,
                          width: 2,
                        ),
                      ),
                      child: Icon(
                        taskSwatches[bin].icon,
                        size: 36,
                        color: NexusTheme.textPrimary,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}
