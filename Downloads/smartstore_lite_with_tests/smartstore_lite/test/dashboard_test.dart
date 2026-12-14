import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:smartstore_lite/core/theme/app_theme.dart';
import 'package:smartstore_lite/data/models/user_model.dart';
import 'package:smartstore_lite/data/models/dashboard_summary.dart';
import 'package:smartstore_lite/data/repositories/dashboard_repository.dart';
import 'package:smartstore_lite/services/voice_service.dart';
import 'package:smartstore_lite/viewmodels/auth_viewmodel.dart';
import 'package:smartstore_lite/viewmodels/dashboard_viewmodel.dart';
import 'package:smartstore_lite/views/screens/dashboard_screen.dart';

/// Stands in for the database and the network.
class FakeRepository implements DashboardRepository {
  final network = StreamController<bool>.broadcast();
  bool fails = false;
  int pending = 0;
  int? askedSince;
  List<String> lowStock = [];

  @override
  Future<List<String>> getLowStockNames() async => lowStock;

  @override
  Future<DashboardSummary> getSummary(int since) async {
    if (fails) throw Exception('database closed');
    askedSince = since;
    return DashboardSummary(
      stockValue: 190,
      lowStockCount: 1,
      todayMovements: 3,
      pendingChanges: pending,
    );
  }

  @override
  Future<bool> isOnline() async => true;

  @override
  Stream<bool> watchOnline() => network.stream;
}

/// Nobody signed in, which is enough to draw the Dashboard.
class FakeAuth extends ChangeNotifier implements AuthViewModel {
  @override
  AppUser? get currentUser => null;

  @override
  bool get isManager => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Remembers what it was asked to say.
class FakeVoice extends VoiceService {
  String? spoken;

  @override
  Future<void> speak(String text) async => spoken = text;
}

void main() {
  late FakeRepository repository;
  late DashboardViewModel vm;

  setUp(() {
    repository = FakeRepository();
    vm = DashboardViewModel(repository,
        now: () => DateTime(2026, 12, 3, 15, 30));
  });

  tearDown(() => vm.dispose());

  test('loads the totals, counting movements from midnight', () async {
    await vm.load();
    expect(vm.summary!.stockValue, 190);
    expect(vm.isLoading, isFalse);
    expect(repository.askedSince, DateTime(2026, 12, 3).millisecondsSinceEpoch);
  });

  test('sync status follows the network and the waiting changes', () async {
    await vm.load();
    expect(vm.syncStatus, 'Online, no changes waiting');

    repository.pending = 2;
    await vm.load();
    repository.network.add(false);
    await Future<void>.delayed(Duration.zero);
    expect(vm.syncStatus, 'Offline, 2 changes waiting');
  });

  test('the low-stock list is turned into a sentence', () async {
    expect(await vm.lowStockAnnouncement(), 'No products are low on stock.');
    repository.lowStock = ['Milk', 'Rice'];
    expect(await vm.lowStockAnnouncement(),
        '2 products are low on stock: Milk, Rice.');
  });

  test('a database error gives a message instead of crashing', () async {
    repository.fails = true;
    await vm.load();
    expect(vm.errorMessage, isNotNull);
    expect(vm.isLoading, isFalse);
  });

  testWidgets('shows the totals and hides Reports from staff', (tester) async {
    // A narrow phone, where an overflowing tile would fail the test.
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    repository.lowStock = ['Milk'];
    final voice = FakeVoice();
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<VoiceService>.value(value: voice),
        Provider<DashboardRepository>.value(value: repository),
        ChangeNotifierProvider<AuthViewModel>(create: (_) => FakeAuth()),
      ],
      child: MaterialApp(theme: AppTheme.light, home: const DashboardScreen()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('190.00'), findsOneWidget);
    expect(find.text('Online, no changes waiting'), findsOneWidget);
    expect(find.text('Reports'), findsNothing);

    await tester.ensureVisible(find.text('Read low-stock list'));
    await tester.tap(find.text('Read low-stock list'));
    await tester.pumpAndSettle();
    expect(voice.spoken, '1 product is low on stock: Milk.');
  });
}
