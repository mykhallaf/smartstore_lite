import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:smartstore_lite/data/models/dashboard_summary.dart';
import 'package:smartstore_lite/data/repositories/dashboard_repository.dart';
import 'package:smartstore_lite/viewmodels/dashboard_viewmodel.dart';

/// Stands in for the database and the network.
class FakeRepository implements DashboardRepository {
  final network = StreamController<bool>();
  bool fails = false;
  int pending = 0;
  int? askedSince;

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

  test('a database error gives a message instead of crashing', () async {
    repository.fails = true;
    await vm.load();
    expect(vm.errorMessage, isNotNull);
    expect(vm.isLoading, isFalse);
  });
}
