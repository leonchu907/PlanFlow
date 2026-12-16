import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:planflow/core/theme/app_theme.dart';
import 'package:planflow/data/models/enums.dart';
import 'package:planflow/data/models/task_item.dart';
import 'package:planflow/providers/plan_provider.dart';
import 'package:planflow/ui/widgets/animated_task_list.dart';
import 'package:planflow/ui/widgets/empty_state_view.dart';
import 'package:planflow/ui/widgets/monthly_calendar_grid.dart';
import 'package:planflow/ui/widgets/task_card.dart';

void main() {
  testWidgets('TaskCard 渲染任务信息并响应勾选完成回调', (WidgetTester tester) async {
    var toggled = false;
    const sampleTask = TaskItem(
      id: 'task-widget-1',
      title: '完成编译原理期中复习',
      notes: '重点梳理语法分析与中间代码生成',
      dimension: PlanDimension.daily,
      dueDate: '2026-11-23',
      priority: TaskPriority.high,
      tags: <String>['学习', '考试'],
      createdAt: 1000,
      updatedAt: 1000,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme(),
        darkTheme: AppTheme.darkTheme(),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: TaskCard(
              task: sampleTask,
              showDimensionBadge: true,
              onToggleComplete: () => toggled = true,
              onEdit: () {},
              onDelete: () {},
            ),
          ),
        ),
      ),
    );

    expect(find.text('完成编译原理期中复习'), findsOneWidget);
    expect(find.text('高优'), findsOneWidget);
    expect(find.text('#学习'), findsOneWidget);
    expect(find.text('#考试'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('task_check_task-widget-1')));
    await tester.pump();
    expect(toggled, isTrue);
  });

  testWidgets('MonthlyCalendarGrid 渲染月历并响应日期点击', (WidgetTester tester) async {
    DateTime? selected;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: MonthlyCalendarGrid(
              year: 2026,
              month: 11,
              selectedDate: DateTime(2026, 11, 10),
              daySummaries: const <String, DayTaskSummary>{
                '2026-11-15': DayTaskSummary(
                  total: 3,
                  completed: 2,
                  hasHighPriorityPending: true,
                ),
              },
              compact: true,
              onSelectDate: (DateTime date) => selected = date,
            ),
          ),
        ),
      ),
    );

    expect(find.text('周一'), findsOneWidget);
    expect(find.text('周日'), findsOneWidget);

    await tester.tap(find.text('15').first);
    await tester.pump();
    expect(selected, DateTime(2026, 11, 15));
  });

  testWidgets('EmptyStateView 渲染占位文案与操作按钮', (WidgetTester tester) async {
    var tapped = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme(),
        home: Scaffold(
          body: EmptyStateView(
            icon: Icons.wb_sunny_outlined,
            title: '暂无待办任务',
            subtitle: '点击下方按钮创建第一条任务',
            actionLabel: '新建任务',
            onAction: () => tapped = true,
          ),
        ),
      ),
    );

    expect(find.text('暂无待办任务'), findsOneWidget);
    await tester.tap(find.text('新建任务'));
    await tester.pump();
    expect(tapped, isTrue);
  });

  testWidgets('AnimatedTaskList 勾选任务后平滑动画移至底部且无异常', (WidgetTester tester) async {
    var tasks = <TaskItem>[
      const TaskItem(
        id: 't1',
        title: '第一项任务',
        dimension: PlanDimension.daily,
        dueDate: '2026-12-16',
        priority: TaskPriority.high,
        createdAt: 1000,
        updatedAt: 1000,
      ),
      const TaskItem(
        id: 't2',
        title: '第二项任务',
        dimension: PlanDimension.daily,
        dueDate: '2026-12-16',
        priority: TaskPriority.medium,
        createdAt: 2000,
        updatedAt: 2000,
      ),
      const TaskItem(
        id: 't3',
        title: '第三项任务',
        dimension: PlanDimension.daily,
        dueDate: '2026-12-16',
        priority: TaskPriority.low,
        createdAt: 3000,
        updatedAt: 3000,
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme(),
        home: StatefulBuilder(
          builder: (context, setState) {
            return Scaffold(
              body: AnimatedTaskList(
                scopeKey: '2026-12-16',
                tasks: tasks,
                itemBuilder: (context, task, {required bool isAnimatingOut}) {
                  return TaskCard(
                    task: task,
                    enableSwipe: !isAnimatingOut,
                    onToggleComplete: () {
                      setState(() {
                        final updated = tasks
                            .map(
                              (t) => t.id == task.id
                                  ? t.copyWith(isCompleted: !t.isCompleted)
                                  : t,
                            )
                            .toList();
                        updated.sort((a, b) {
                          if (a.isCompleted != b.isCompleted) {
                            return a.isCompleted ? 1 : -1;
                          }
                          return a.createdAt.compareTo(b.createdAt);
                        });
                        tasks = updated;
                      });
                    },
                    onEdit: () {},
                    onDelete: () {},
                  );
                },
              ),
            );
          },
        ),
      ),
    );

    final yBefore = tester.getTopLeft(find.text('第一项任务')).dy;
    final ySecondBefore = tester.getTopLeft(find.text('第二项任务')).dy;
    expect(yBefore, lessThan(ySecondBefore));

    await tester.tap(find.byKey(const ValueKey<String>('task_check_t1')));
    await tester.pump(const Duration(milliseconds: 50));
    // 短暂停顿期内仍在原位展示勾选态反馈
    expect(find.text('第一项任务'), findsOneWidget);

    // 等待延迟与过渡动画完全结束
    await tester.pumpAndSettle(const Duration(milliseconds: 600));

    final yAfter = tester.getTopLeft(find.text('第一项任务')).dy;
    final yThirdAfter = tester.getTopLeft(find.text('第三项任务')).dy;
    expect(yAfter, greaterThan(yThirdAfter));
  });

  testWidgets('AnimatedTaskList 移动端左滑删除不与离场动画冲突', (WidgetTester tester) async {
    var tasks = <TaskItem>[
      const TaskItem(
        id: 'swipe-1',
        title: '待左滑删除任务',
        dimension: PlanDimension.daily,
        dueDate: '2026-12-16',
        priority: TaskPriority.high,
        createdAt: 1000,
        updatedAt: 1000,
      ),
      const TaskItem(
        id: 'swipe-2',
        title: '保留任务',
        dimension: PlanDimension.daily,
        dueDate: '2026-12-16',
        priority: TaskPriority.medium,
        createdAt: 2000,
        updatedAt: 2000,
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme(),
        home: StatefulBuilder(
          builder: (context, setState) {
            return Scaffold(
              body: AnimatedTaskList(
                scopeKey: 'swipe-test',
                tasks: tasks,
                itemBuilder: (context, task, {required bool isAnimatingOut}) {
                  return TaskCard(
                    task: task,
                    enableSwipe: !isAnimatingOut,
                    onToggleComplete: () {},
                    onEdit: () {},
                    onDelete: () {
                      setState(() {
                        tasks = tasks.where((t) => t.id != task.id).toList();
                      });
                    },
                  );
                },
              ),
            );
          },
        ),
      ),
    );

    await tester.drag(find.text('待左滑删除任务'), const Offset(-500, 0));
    await tester.pumpAndSettle();

    expect(find.text('待左滑删除任务'), findsNothing);
    expect(find.text('保留任务'), findsOneWidget);
  });
}
