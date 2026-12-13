import 'package:shikkit_core/shikkit_core.dart';
import 'package:test/test.dart';

/// Host-side stand-in. The registry must not depend on any domain type.
class _HostItem {
  _HostItem(this.hostKey, [this.generation = 0]);

  final String hostKey;
  final int generation;
}

OpaqueRefRegistry<_HostItem> _registry(String prefix) {
  return OpaqueRefRegistry<_HostItem>(prefix, keyOf: (item) => item.hostKey);
}

void main() {
  group('OpaqueRefRegistry', () {
    test('issues <prefix><n> handles monotonic from 1', () {
      final registry = _registry('p');
      final items = [
        _HostItem('host-key-alpha'),
        _HostItem('host-key-beta'),
        _HostItem('host-key-gamma'),
      ];

      final refs = registry.register(items);

      expect(refs, ['p1', 'p2', 'p3']);
      expect(registry.prefix, 'p');
      for (final ref in refs) {
        expect(ref, matches(RegExp(r'^p[1-9][0-9]*$')));
        expect(ref, isNot(contains('host-key')));
      }
      expect(registry.resolve('p1'), same(items[0]));
      expect(registry.resolve('p2'), same(items[1]));
      expect(registry.resolve('p3'), same(items[2]));
    });

    test('register and sync share one monotonic counter', () {
      final registry = _registry('p');

      expect(registry.register([_HostItem('a')]), ['p1']);
      expect(registry.sync([_HostItem('a'), _HostItem('b')]), ['p1', 'p2']);
      expect(registry.register([_HostItem('c')]), ['p3']);
    });

    test('register is additive across pages', () {
      final registry = _registry('p');
      final page1 = [_HostItem('page-1-a'), _HostItem('page-1-b')];
      final page2 = [_HostItem('page-2-a')];

      expect(registry.register(page1), ['p1', 'p2']);
      expect(registry.register(page2), ['p3']);

      expect(registry.resolve('p1'), same(page1[0]));
      expect(registry.resolve('p2'), same(page1[1]));
      expect(registry.refFor('page-1-a'), 'p1');
      expect(registry.containsRef('p1'), isTrue);
      expect(registry.containsRef('p2'), isTrue);
    });

    test('register keeps the handle and stores the latest item', () {
      final registry = _registry('p');
      final first = _HostItem('same', 1);
      final second = _HostItem('same', 2);

      expect(registry.register([first]), ['p1']);
      expect(registry.register([second]), ['p1']);

      expect(registry.resolve('p1'), same(second));
      expect(registry.refFor('same'), 'p1');
    });

    test(
      'register and sync return refs in input order, duplicates included',
      () {
        final registry = _registry('p');
        final a = _HostItem('a');
        final b = _HostItem('b');
        final c = _HostItem('c');
        final d = _HostItem('d');

        expect(registry.register([a, a, b]), ['p1', 'p1', 'p2']);
        expect(registry.resolve('p1'), same(a));

        expect(registry.register([b, a, c, a]), ['p2', 'p1', 'p3', 'p1']);
        expect(registry.sync([c, b, d, c]), ['p3', 'p2', 'p4', 'p3']);
        expect(registry.resolve('p1'), isNull);
        expect(registry.refFor('a'), isNull);
      },
    );

    test('sync reconciles without shifting survivors', () {
      final registry = _registry('p');
      final a = _HostItem('a', 1);
      final b = _HostItem('b', 1);
      final c = _HostItem('c', 1);
      final aNext = _HostItem('a', 2);
      final cNext = _HostItem('c', 2);
      final d = _HostItem('d');

      expect(registry.register([a, b, c]), ['p1', 'p2', 'p3']);

      expect(registry.sync([cNext, aNext, d]), ['p3', 'p1', 'p4']);

      expect(registry.resolve('p1'), same(aNext));
      expect(registry.resolve('p3'), same(cNext));
      expect(registry.resolve('p4'), same(d));
      expect(registry.resolve('p2'), isNull);
      expect(registry.refFor('b'), isNull);
      expect(registry.containsRef('p2'), isFalse);
      expect(registry.containsRef('p1'), isTrue);
      expect(registry.containsRef('p3'), isTrue);
      expect(registry.refFor('a'), 'p1');
      expect(registry.refFor('c'), 'p3');
    });

    test('a key re-seen after sync invalidation gets a fresh number', () {
      final registry = _registry('p');
      final a = _HostItem('a');
      final b = _HostItem('b');
      final c = _HostItem('c');
      final filler = _HostItem('filler');
      final cAgain = _HostItem('c', 2);

      expect(registry.sync([a, b, c]), ['p1', 'p2', 'p3']);
      expect(registry.sync([a, b]), ['p1', 'p2']);
      expect(registry.register([filler]), ['p4']);
      expect(registry.register([cAgain]), ['p5']);

      expect(registry.resolve('p3'), isNull);
      expect(registry.containsRef('p3'), isFalse);
      expect(registry.resolve('p5'), same(cAgain));
      expect(registry.refFor('c'), 'p5');
      expect(registry.resolve('p1'), same(a));
      expect(registry.resolve('p2'), same(b));
    });

    test('sync of an empty collection invalidates every live handle', () {
      final registry = _registry('p');
      registry.register([_HostItem('a'), _HostItem('b')]);

      expect(registry.sync(const <_HostItem>[]), isEmpty);

      expect(registry.resolve('p1'), isNull);
      expect(registry.resolve('p2'), isNull);
      expect(registry.refFor('a'), isNull);
      expect(registry.register([_HostItem('a')]), ['p3']);
      expect(registry.resolve('p1'), isNull);
    });

    test(
      'resolve and refFor reject unknown, malformed, and invalidated handles',
      () {
        final registry = _registry('p');
        registry.register([_HostItem('known')]);
        registry.sync(const <_HostItem>[]);

        expect(registry.resolve('p1'), isNull);
        expect(registry.resolve('p99'), isNull);
        expect(registry.resolve(''), isNull);
        expect(registry.resolve('p'), isNull);
        expect(registry.resolve('c1'), isNull);
        expect(registry.resolve('pX'), isNull);
        expect(registry.resolve('p1a'), isNull);
        expect(registry.resolve('pp1'), isNull);
        expect(registry.refFor('never-seen'), isNull);
        expect(registry.refFor('known'), isNull);
        expect(registry.containsRef('p1'), isFalse);
        expect(registry.containsRef('p99'), isFalse);
        expect(registry.containsRef(''), isFalse);
        expect(registry.containsRef('c1'), isFalse);
      },
    );

    test('registries with different prefixes are independent', () {
      final search = _registry('p');
      final lines = _registry('c');
      final searchItem = _HostItem('shared-key', 1);
      final lineItem = _HostItem('shared-key', 2);

      expect(search.register([searchItem]), ['p1']);
      expect(lines.register([lineItem]), ['c1']);

      expect(search.resolve('p1'), same(searchItem));
      expect(lines.resolve('c1'), same(lineItem));
      expect(search.resolve('c1'), isNull);
      expect(lines.resolve('p1'), isNull);
      expect(search.refFor('shared-key'), 'p1');
      expect(lines.refFor('shared-key'), 'c1');
      expect(search.containsRef('c1'), isFalse);
      expect(lines.containsRef('p1'), isFalse);
    });

    test('registries with the same prefix share no state', () {
      final first = _registry('p');
      final second = _registry('p');
      final firstItem = _HostItem('k', 1);
      final secondItem = _HostItem('k', 2);

      expect(first.register([firstItem]), ['p1']);
      expect(second.resolve('p1'), isNull);
      expect(second.refFor('k'), isNull);

      expect(second.register([secondItem]), ['p1']);
      expect(second.resolve('p1'), same(secondItem));
      expect(first.resolve('p1'), same(firstItem));

      first.clear();
      expect(first.resolve('p1'), isNull);
      expect(second.resolve('p1'), same(secondItem));
    });

    test('clear invalidates every handle and does not reset the counter', () {
      final registry = _registry('p');
      final again = _HostItem('a', 2);

      expect(registry.register([_HostItem('a'), _HostItem('b')]), ['p1', 'p2']);

      registry.clear();

      expect(registry.resolve('p1'), isNull);
      expect(registry.resolve('p2'), isNull);
      expect(registry.refFor('a'), isNull);
      expect(registry.refFor('b'), isNull);
      expect(registry.containsRef('p1'), isFalse);
      expect(registry.containsRef('p2'), isFalse);

      expect(registry.register([again]), ['p3']);
      expect(registry.resolve('p3'), same(again));
      expect(registry.resolve('p1'), isNull);
      expect(registry.resolve('p2'), isNull);
    });

    test('an empty register allocates nothing', () {
      final registry = _registry('o');

      expect(registry.register(const <_HostItem>[]), isEmpty);
      expect(registry.register([_HostItem('only')]), ['o1']);
    });
  });
}
