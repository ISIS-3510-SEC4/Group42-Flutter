import 'package:espoti/features/coffee/coffee_local_store.dart';
import 'package:espoti/models/coffee_contribution.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Sprint 4 · Local Storage (Buy Me a Coffee).
///
/// In unit tests sqflite has no native backend, so CoffeeLocalStore uses its
/// JSON fallback (SharedPreferences mock). The SQLite path and the v3 → v4
/// migration must be checked on a device (see 05_LOCAL_STORAGE/TESTING_GUIDE).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  CoffeeContribution base({
    String id = 'c1',
    CoffeeStatus status = CoffeeStatus.created,
    StatusSource source = StatusSource.local,
    int updatedAt = 100,
  }) =>
      CoffeeContribution(
        id: id,
        userId: 'u1',
        amountCop: 5000,
        provider: 'WOMPI_SANDBOX',
        status: status,
        statusSource: source,
        createdAt: 100,
        updatedAt: updatedAt,
      );

  group('CoffeeContribution.merge', () {
    test('a local record can never declare a payment result', () {
      final merged = CoffeeContribution.merge(
          null, base(status: CoffeeStatus.approved, source: StatusSource.local));
      expect(merged.status, CoffeeStatus.checkoutOpened);
      expect(merged.isVerifiedSuccess, isFalse);
    });

    test('a verified result is never replaced by a local update', () {
      final verified =
          base(status: CoffeeStatus.approved, source: StatusSource.server, updatedAt: 200);
      final late =
          base(status: CoffeeStatus.checkoutOpened, updatedAt: 999);
      final merged = CoffeeContribution.merge(verified, late);
      expect(merged.status, CoffeeStatus.approved);
      expect(merged.isVerifiedSuccess, isTrue);
    });

    test('a verified result wins over a local cancel', () {
      final cancelled = base(status: CoffeeStatus.cancelled, updatedAt: 500);
      final verified =
          base(status: CoffeeStatus.approved, source: StatusSource.server, updatedAt: 300);
      expect(CoffeeContribution.merge(cancelled, verified).status,
          CoffeeStatus.approved);
    });

    test('a late pending (duplicate response) does not reopen a final state', () {
      final declined =
          base(status: CoffeeStatus.declined, source: StatusSource.server, updatedAt: 200);
      final pendingFromServer =
          base(status: CoffeeStatus.checkoutOpened, source: StatusSource.server, updatedAt: 300);
      expect(CoffeeContribution.merge(declined, pendingFromServer).status,
          CoffeeStatus.declined);
    });

    test('otherwise the most recent update wins', () {
      final a = base(status: CoffeeStatus.created, updatedAt: 100);
      final b = base(status: CoffeeStatus.checkoutOpened, updatedAt: 200);
      expect(CoffeeContribution.merge(a, b).status, CoffeeStatus.checkoutOpened);
      expect(CoffeeContribution.merge(b, a).status, CoffeeStatus.checkoutOpened);
    });
  });

  test('row round trip keeps every field', () {
    final c = base(status: CoffeeStatus.checkoutOpened).copyWith(lastError: 'x');
    final back = CoffeeContribution.tryFromRow(c.toRow())!;
    expect(back.toRow(), c.toRow());
  });

  test('server document is read as server-verified', () {
    final c = CoffeeContribution.tryFromFirestore({
      'id': 'c9',
      'userId': 'u1',
      'amountInCents': 1000000,
      'status': 'APPROVED',
      'provider': 'WOMPI_SANDBOX',
      'transactionId': 't-1',
      'createdAtClient': 1,
      'verifiedAt': 5,
    })!;
    expect(c.amountCop, 10000);
    expect(c.isVerifiedSuccess, isTrue);
    expect(c.confirmedAt, 5);
  });

  test('unknown provider status maps to created; PENDING to checkoutOpened', () {
    expect(CoffeeStatus.fromWire('??'), CoffeeStatus.created);
    expect(CoffeeStatus.fromWire('pending'), CoffeeStatus.checkoutOpened);
  });

  group('CoffeeLocalStore (JSON fallback)', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('persists, reads back and lists pending contributions', () async {
      final store = CoffeeLocalStore.instance;
      await store.save(base(id: 'p1', status: CoffeeStatus.checkoutOpened));
      await store.save(base(id: 'p2', status: CoffeeStatus.cancelled));

      expect((await store.byId('u1', 'p1'))!.status, CoffeeStatus.checkoutOpened);
      expect((await store.forUser('u1')).length, 2);
      expect((await store.pending('u1')).map((c) => c.id), ['p1']);
      expect(await store.forUser('other'), isEmpty);
    });

    test('saving twice keeps one record (idempotent by id)', () async {
      final store = CoffeeLocalStore.instance;
      await store.save(base(id: 'dup'));
      await store.save(base(id: 'dup', status: CoffeeStatus.checkoutOpened, updatedAt: 200));
      final all = await store.forUser('u1');
      expect(all.where((c) => c.id == 'dup').length, 1);
      expect(all.first.status, CoffeeStatus.checkoutOpened);
    });

    test('corrupt stored JSON does not throw', () async {
      SharedPreferences.setMockInitialValues(
          {'espoti_coffee_contributions_v1_u1': '{not json'});
      expect(await CoffeeLocalStore.instance.forUser('u1'), isEmpty);
    });
  });
}
