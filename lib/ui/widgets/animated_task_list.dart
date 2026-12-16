import 'dart:async';
import 'package:flutter/material.dart';
import '../../data/models/task_item.dart';

typedef AnimatedTaskItemBuilder = Widget Function(
  BuildContext context,
  TaskItem task, {
  required bool isAnimatingOut,
});

/// 支持流畅排序、完成过渡与手势无冲突动画的任务列表组件
///
/// 核心保障：
/// 1. 列表项与离场副本均绑定独立 `ValueKey`，避免 `AnimatedList` 索引前移时复用相邻任务状态导致的闪烁；
/// 2. 移动端通过 `Dismissible` 左滑删除时，先调用 [suppressNextRemovalAnimation] 通知列表静默移除，
///    彻底避免与 `Dismissible` 自带的滑动折叠动画冲突；
/// 3. 勾选/取消完成时先原地停留 220ms 展示勾选反馈（同时兼容移动端右滑回弹），再通过 LCS 最小差异算法
///    仅对移位任务执行丝滑的折叠淡出 + 方向滑入微缩放展开动画。
class AnimatedTaskList extends StatefulWidget {
  const AnimatedTaskList({
    super.key,
    required this.tasks,
    required this.itemBuilder,
    this.scopeKey,
    this.padding,
    this.shrinkWrap = false,
    this.physics,
    this.completionDelay = const Duration(milliseconds: 220),
    this.removeDuration = const Duration(milliseconds: 260),
    this.insertDuration = const Duration(milliseconds: 320),
  });

  /// 标记某个任务已由 `Dismissible` 左滑完成离场动画，下一次从列表移除时直接零时长卸载，防止双重动画冲突
  static void suppressNextRemovalAnimation(String taskId) {
    _suppressedRemovalIds.add(taskId);
  }

  static final Set<String> _suppressedRemovalIds = <String>{};

  final List<TaskItem> tasks;
  final AnimatedTaskItemBuilder itemBuilder;

  /// 视图作用域键（如切换日期/周/月/学期时变化，触发无动画瞬时重置）
  final Object? scopeKey;
  final EdgeInsetsGeometry? padding;
  final bool shrinkWrap;
  final ScrollPhysics? physics;

  /// 勾选状态变化后开始滑移前的短暂停顿，让用户看清勾选反馈并兼容移动端右滑回弹
  final Duration completionDelay;
  final Duration removeDuration;
  final Duration insertDuration;

  @override
  State<AnimatedTaskList> createState() => _AnimatedTaskListState();
}

class _AnimatedTaskListState extends State<AnimatedTaskList> {
  GlobalKey<AnimatedListState> _listKey = GlobalKey<AnimatedListState>();
  late List<TaskItem> _displayed;
  Timer? _reorderTimer;

  /// 记录处于短暂停顿期内等待移位的任务 ID，避免期间父组件重建提前打断动画节奏
  final Set<String> _pendingReorderIds = <String>{};

  /// 记录刚插入项的滑入方向偏移
  final Map<String, Offset> _incomingOffsets = <String, Offset>{};

  int _outgoingSequence = 0;

  @override
  void initState() {
    super.initState();
    _displayed = List<TaskItem>.from(widget.tasks);
  }

  @override
  void dispose() {
    _reorderTimer?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant AnimatedTaskList oldWidget) {
    super.didUpdateWidget(oldWidget);

    // 切换了日期/周/月/学期作用域：直接重建列表避免跨页飞入动画
    if (widget.scopeKey != oldWidget.scopeKey) {
      _reorderTimer?.cancel();
      _pendingReorderIds.clear();
      _incomingOffsets.clear();
      _displayed = List<TaskItem>.from(widget.tasks);
      _listKey = GlobalKey<AnimatedListState>();
      return;
    }

    final target = widget.tasks;
    final oldById = <String, TaskItem>{
      for (final item in _displayed) item.id: item,
    };
    final targetById = <String, TaskItem>{
      for (final item in target) item.id: item,
    };

    final sameIdSet = oldById.length == targetById.length &&
        oldById.keys.every(targetById.containsKey);
    final orderChanged = _hasOrderChanged(_displayed, target);

    final newlyToggledIds = <String>{
      for (final t in target)
        if (oldById[t.id] != null && oldById[t.id]!.isCompleted != t.isCompleted)
          t.id,
    };

    // 情况 1：刚勾选/取消完成导致需要移位 -> 先原地更新完成态并延迟 220ms 后平滑滑移
    if (sameIdSet &&
        orderChanged &&
        newlyToggledIds.isNotEmpty &&
        widget.completionDelay > Duration.zero) {
      _pendingReorderIds.addAll(newlyToggledIds);
      _updateDisplayedItemsInPlace(targetById);
      _scheduleDelayedReorder();
      return;
    }

    // 情况 2：处于 220ms 停顿期内发生无关的父组件重建（如鼠标悬停/进度条/同步图标刷新）
    // 保持当前停留等待状态，不提前打断定时器
    if (sameIdSet &&
        orderChanged &&
        _reorderTimer?.isActive == true &&
        _pendingReorderIds.isNotEmpty) {
      _updateDisplayedItemsInPlace(targetById);
      return;
    }

    // 情况 3：增删任务、切换排序方式或停顿期内再次反转回原顺序 -> 立即执行差异动画
    _reorderTimer?.cancel();
    _pendingReorderIds.clear();
    _applyDiff(target);
  }

  void _updateDisplayedItemsInPlace(Map<String, TaskItem> targetById) {
    for (var i = 0; i < _displayed.length; i++) {
      final updated = targetById[_displayed[i].id];
      if (updated != null) {
        _displayed[i] = updated;
      }
    }
  }

  void _scheduleDelayedReorder() {
    _reorderTimer?.cancel();
    _reorderTimer = Timer(widget.completionDelay, () {
      if (!mounted) return;
      _pendingReorderIds.clear();
      _applyDiff(widget.tasks);
    });
  }

  bool _hasOrderChanged(List<TaskItem> a, List<TaskItem> b) {
    if (a.length != b.length) return true;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id) return true;
    }
    return false;
  }

  void _applyDiff(List<TaskItem> target) {
    final listState = _listKey.currentState;
    if (listState == null) {
      _displayed = List<TaskItem>.from(target);
      return;
    }

    final oldIds = _displayed.map((e) => e.id).toList();
    final newIds = target.map((e) => e.id).toList();

    final oldIndexMap = <String, int>{
      for (var i = 0; i < oldIds.length; i++) oldIds[i]: i,
    };
    final newIndexMap = <String, int>{
      for (var i = 0; i < newIds.length; i++) newIds[i]: i,
    };
    final targetById = <String, TaskItem>{
      for (final item in target) item.id: item,
    };

    // 使用最长公共子序列（LCS）保留未移位任务，仅对真正移位/增删任务做动画
    final keepIds = _computeLcsIdSet(oldIds, newIds);

    // 1. 逆序移除不在 LCS 中的旧元素
    for (var i = _displayed.length - 1; i >= 0; i--) {
      final item = _displayed[i];
      if (!keepIds.contains(item.id)) {
        final removed = _displayed.removeAt(i);
        final isDeleted = !targetById.containsKey(removed.id);

        // 若该删除已由移动端 Dismissible 左滑完成视觉离场，零时长直接卸载，彻底杜绝双重动画冲突
        if (isDeleted &&
            AnimatedTaskList._suppressedRemovalIds.remove(removed.id)) {
          listState.removeItem(
            i,
            (context, animation) => const SizedBox.shrink(),
            duration: Duration.zero,
          );
          continue;
        }

        final latestSnapshot = targetById[removed.id] ?? removed;
        final newIdx = newIndexMap[removed.id];
        final movingDown = newIdx != null && newIdx > i;
        final movingUp = newIdx != null && newIdx < i;
        final outKey = ValueKey<String>(
          'removing_${removed.id}_${_outgoingSequence++}',
        );

        listState.removeItem(
          i,
          (context, animation) => _AnimatedTaskEntry(
            key: outKey,
            animation: animation,
            isAnimatingOut: true,
            slideOffset: movingDown
                ? const Offset(0, 0.10)
                : (movingUp ? const Offset(0, -0.10) : const Offset(-0.05, 0)),
            child: IgnorePointer(
              child: widget.itemBuilder(
                context,
                latestSnapshot,
                isAnimatingOut: true,
              ),
            ),
          ),
          duration: widget.removeDuration,
        );
      }
    }

    // 2. 正序对齐 target：留在 LCS 中的原地更新数据，新增或移入的平滑展开插入
    for (var j = 0; j < target.length; j++) {
      final targetItem = target[j];
      if (j < _displayed.length && _displayed[j].id == targetItem.id) {
        _displayed[j] = targetItem;
      } else {
        _displayed.insert(j, targetItem);
        final prevIdx = oldIndexMap[targetItem.id];
        final fromAbove = prevIdx != null && prevIdx < j;
        final fromBelow = prevIdx != null && prevIdx > j;
        _incomingOffsets[targetItem.id] = fromAbove
            ? const Offset(0, -0.10)
            : (fromBelow ? const Offset(0, 0.10) : const Offset(0, -0.06));
        listState.insertItem(j, duration: widget.insertDuration);
      }
    }
  }

  /// 计算两个 ID 序列的最长公共子序列（LCS）元素集合
  Set<String> _computeLcsIdSet(List<String> a, List<String> b) {
    final m = a.length;
    final n = b.length;
    if (m == 0 || n == 0) return const <String>{};

    final dp = List<List<int>>.generate(
      m + 1,
      (_) => List<int>.filled(n + 1, 0),
    );
    for (var i = m - 1; i >= 0; i--) {
      for (var j = n - 1; j >= 0; j--) {
        if (a[i] == b[j]) {
          dp[i][j] = dp[i + 1][j + 1] + 1;
        } else {
          final down = dp[i + 1][j];
          final right = dp[i][j + 1];
          dp[i][j] = down >= right ? down : right;
        }
      }
    }

    final result = <String>{};
    var i = 0;
    var j = 0;
    while (i < m && j < n) {
      if (a[i] == b[j]) {
        result.add(a[i]);
        i++;
        j++;
      } else if (dp[i + 1][j] >= dp[i][j + 1]) {
        i++;
      } else {
        j++;
      }
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedList(
      key: _listKey,
      initialItemCount: _displayed.length,
      padding: widget.padding,
      shrinkWrap: widget.shrinkWrap,
      physics: widget.physics,
      itemBuilder: (context, index, animation) {
        if (index < 0 || index >= _displayed.length) {
          return const SizedBox.shrink();
        }
        final task = _displayed[index];
        final offset = _incomingOffsets[task.id] ?? const Offset(0, -0.06);
        // 关键：为每个任务绑定稳定的 ValueKey，确保上方位移离场结束、槽位索引前移时
        // 不会发生相邻 TaskCard 状态错位复用，彻底消除沉底后的闪烁问题
        return _AnimatedTaskEntry(
          key: ValueKey<String>('item_${task.id}'),
          animation: animation,
          isAnimatingOut: false,
          slideOffset: offset,
          child: widget.itemBuilder(
            context,
            task,
            isAnimatingOut: false,
          ),
        );
      },
    );
  }
}

/// 独立持有并安全释放 `CurvedAnimation` 的列表项动画容器
class _AnimatedTaskEntry extends StatefulWidget {
  const _AnimatedTaskEntry({
    super.key,
    required this.animation,
    required this.isAnimatingOut,
    required this.slideOffset,
    required this.child,
  });

  final Animation<double> animation;
  final bool isAnimatingOut;
  final Offset slideOffset;
  final Widget child;

  @override
  State<_AnimatedTaskEntry> createState() => _AnimatedTaskEntryState();
}

class _AnimatedTaskEntryState extends State<_AnimatedTaskEntry> {
  late CurvedAnimation _curved;

  @override
  void initState() {
    super.initState();
    _curved = _createCurved(widget.animation);
  }

  @override
  void didUpdateWidget(covariant _AnimatedTaskEntry oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation ||
        oldWidget.isAnimatingOut != widget.isAnimatingOut) {
      _curved.dispose();
      _curved = _createCurved(widget.animation);
    }
  }

  CurvedAnimation _createCurved(Animation<double> parent) {
    return CurvedAnimation(
      parent: parent,
      curve: widget.isAnimatingOut
          ? Curves.easeInOutCubic
          : Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    _curved.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 始终保持一致的组件树层级，避免动画结束瞬间切换子树结构导致子组件重建闪烁
    return AnimatedBuilder(
      animation: _curved,
      builder: (context, child) {
        final t = _curved.value.clamp(0.0, 1.0);
        final scale = 0.975 + 0.025 * t;
        final dx = widget.slideOffset.dx * (1.0 - t);
        final dy = widget.slideOffset.dy * (1.0 - t);

        return ClipRect(
          clipBehavior: t < 0.999 ? Clip.hardEdge : Clip.none,
          child: Align(
            alignment: widget.isAnimatingOut
                ? Alignment.topCenter
                : Alignment.center,
            heightFactor: t,
            child: Opacity(
              opacity: t,
              child: FractionalTranslation(
                translation: Offset(dx, dy),
                child: Transform.scale(
                  scale: scale,
                  alignment: Alignment.center,
                  child: child,
                ),
              ),
            ),
          ),
        );
      },
      child: widget.child,
    );
  }
}
