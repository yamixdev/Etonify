import 'package:flutter_test/flutter_test.dart';
import 'package:meow_client/app/latency_dependencies.dart';

void main() {
  test('offline group shows a successful member without inventing egress', () {
    final delays = {'slow': 110, 'fast': 41, 'untested': 15};
    final outcomes = {'slow': true, 'fast': true, 'failed': false};
    final measured = summarizeMeasuredGroupLatency(
      ['slow', 'fast', 'failed', 'untested'],
      (tag) => delays[tag],
      (tag) => outcomes[tag],
    );
    expect(measured, (delay: 41, unavailable: false));
    expect(
      summarizeMeasuredGroupLatency(
        ['failed', 'untested'],
        (_) => null,
        (tag) => outcomes[tag],
      ).unavailable,
      isFalse,
    );
    expect(
      summarizeMeasuredGroupLatency(
        ['failed'],
        (_) => null,
        (tag) => outcomes[tag],
      ).unavailable,
      isTrue,
    );
  });
  test(
    'group selection only reuses recent terminal results on this network',
    () {
      bool fresh({
        int? time = 950,
        bool? result = true,
        bool invalidated = false,
      }) => latencyResultIsFresh(
        result: result,
        measuredAtSeconds: time,
        nowSeconds: 1000,
        maxAgeSeconds: 60,
        invalidated: invalidated,
      );
      expect(fresh(), isTrue);
      expect(fresh(result: false), isTrue);
      expect(fresh(time: 939), isFalse);
      expect(fresh(time: null), isFalse);
      expect(fresh(time: 0), isFalse);
      expect(fresh(time: 1100), isFalse);
      expect(fresh(result: null), isFalse);
      expect(fresh(invalidated: true), isFalse);
    },
  );
  test(
    'group check expands nested groups into unique concrete server tags',
    () {
      expect(
        latencyConcreteGroupTags(
          'parent',
          {
            'parent': ['child', 'leaf-a', 'missing'],
            'child': ['leaf-a', 'leaf-b', 'parent'],
          },
          const {'leaf-a', 'leaf-b'},
        ),
        ['leaf-a', 'leaf-b'],
      );
    },
  );
  test('target follows nested selections and rejects cycles', () {
    expect(
      latencyTargetTag('LTE', {'LTE': 'region', 'region': 'cand-43'}),
      'cand-43',
    );
    expect(latencyTargetTag('direct', {}), 'direct');
    expect(latencyTargetTag('a', {'a': 'b', 'b': 'a'}), isNull);
  });
  test(
    'hidden leaf refreshes provider and nested visible ancestors immediately',
    () {
      expect(
        latencyAffectedTags(
          ['hidden-candidate'],
          {
            'Germany': ['hidden-candidate', 'other'],
            'Auto': ['Germany'],
            'Unrelated': ['other'],
          },
        ),
        {'hidden-candidate', 'Germany', 'Auto'},
      );
    },
  );
  test('cycles and shared candidates are bounded', () {
    expect(
      latencyAffectedTags(
        ['leaf'],
        {
          'a': ['leaf', 'b'],
          'b': ['a', 'leaf'],
        },
      ),
      {'leaf', 'a', 'b'},
    );
  });

  test('reused dependency index resolves nested and visible-only parents', () {
    final index = LatencyDependencyIndex({
      'Germany': ['hidden-candidate'],
      'Auto': ['Germany'],
      'Visible group': ['visible-leaf'],
    });
    expect(index.affectedTags(['hidden-candidate']), {
      'hidden-candidate',
      'Germany',
      'Auto',
    });
    expect(index.affectedTags(['visible-leaf']), {
      'visible-leaf',
      'Visible group',
    });
  });

  test('URLTest budget includes hidden runtime outbound targets', () {
    expect(
      latencySessionOutboundCount(
        visibleOutboundCount: 3,
        runtimeOutboundTags: ['visible', 'cand-01', 'cand-02', 'cand-03'],
      ),
      4,
    );
    expect(
      latencySessionOutboundCount(
        visibleOutboundCount: 7,
        runtimeOutboundTags: const <String>[],
      ),
      7,
    );
  });
}
