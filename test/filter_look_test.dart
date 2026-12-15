// The filter look's order, pins and share-bar widths.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiroikumanojisho/src/utils/components/filter_look.dart';
import 'package:shiroikumanojisho/src/utils/components/pills.dart';

void main() {
  FilterChipSpec chip(String id, {bool on = false, bool token = true}) =>
      FilterChipSpec(id: id, label: id, on: on, token: token, onTap: () {});

  FilterSet make(Map<String, Object> store, {Set<String> on = const {}}) =>
      FilterSet(
        layout: FilterLayout(read: (k) => store[k], write: (k, v) => store[k] = v),
        fixedFirstGroup: 'state',
        fixedLastGroup: 'sort',
        defaultPins: const ['b/x'],
        onLayoutChanged: () {},
        onClearAll: () {},
        onOpenSettings: () {},
        groups: [
          FilterGroupSpec(
            id: 'state',
            title: 'State',
            icon: Icons.apps,
            role: MenuRole.call,
            fixedFirstChip: true,
            chips: [
              chip('all', on: on.isEmpty, token: false),
              chip('1', on: on.contains('1')),
              chip('2', on: on.contains('2')),
            ],
          ),
          FilterGroupSpec(
            id: 'a',
            title: 'A',
            icon: Icons.apps,
            role: MenuRole.message,
            chips: [chip('p', on: on.contains('p')), chip('q')],
          ),
          FilterGroupSpec(
            id: 'b',
            title: 'B',
            icon: Icons.apps,
            role: MenuRole.share,
            chips: [chip('x'), chip('y')],
          ),
          FilterGroupSpec(
            id: 'sort',
            title: 'Sort',
            icon: Icons.sort,
            role: MenuRole.view,
            fixedFirstChip: true,
            chips: [chip('default', on: true, token: false), chip('other')],
          ),
        ],
      );

  test('groups: first and last stay, the others move', () {
    final store = <String, Object>{};
    final set = make(store);
    expect([for (final g in set.orderedGroups) g.id], ['state', 'a', 'b', 'sort']);
    set.moveGroup('b', 'a');
    expect([for (final g in set.orderedGroups) g.id], ['state', 'b', 'a', 'sort']);
    set.moveGroup('sort', 'b');
    set.moveGroup('state', null);
    expect([for (final g in make(store).orderedGroups) g.id], ['state', 'b', 'a', 'sort']);
  });

  test('chips move within their group; the first chip stays first', () {
    final store = <String, Object>{};
    final set = make(store);
    final state = set.groups.first;
    set.moveChip('state', '2', '1');
    expect([for (final c in set.chipsOf(state)) c.id], ['all', '2', '1']);
    set.moveChip('state', 'all', null);
    expect([for (final c in set.chipsOf(state)) c.id], ['all', '2', '1']);
  });

  test('tokens are what is on, never a default; pins', () {
    final store = <String, Object>{};
    expect(make(store).tokens, isEmpty);
    expect(
      [for (final (_, c) in make(store, on: {'2', 'p'}).tokens) c.id],
      ['2', 'p'],
    );
    final set = make(store);
    expect([for (final (_, c) in set.pinned) c.id], ['x']);
    set.pin('a/q', 'b/x');
    expect([for (final (_, c) in set.pinned) c.id], ['q', 'x']);
    set.unpin('b/x');
    expect([for (final (_, c) in set.pinned) c.id], ['q']);
    expect(set.pinnable('state/all'), isFalse);
    expect(set.pinnable('state/1'), isTrue);
  });

  test('share bar: shares, with a least width', () {
    final w = FilterShareBar.widths([90, 9, 1], 100, 10);
    expect(w[2], 10);
    expect(w[1], 10);
    expect(w.fold<double>(0, (a, b) => a + b), closeTo(100, 1e-6));
    expect(FilterShareBar.widths([50, 50], 100, 10), [50, 50]);
    expect(FilterShareBar.widths([1, 1, 1], 20, 10), everyElement(closeTo(20 / 3, 1e-9)));
  });
}
