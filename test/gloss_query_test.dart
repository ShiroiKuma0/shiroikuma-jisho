import 'package:flutter_test/flutter_test.dart';
import 'package:shiroikumanojisho/dictionary.dart';

void main() {
  test('plain words', () {
    final q = GlossQuery.parse('to eat rice');
    expect(q.words, ['eat', 'rice']);
    expect(q.hasOperators, isFalse);
    expect(GlossQuery.looksLikeOperators('to eat rice'), isFalse);
    expect(GlossQuery.looksLikeOperators('man-made'), isFalse);
  });

  test('operators are read', () {
    final q = GlossQuery.parse('"hot dog" bun -cold sauc*');
    expect(q.phrases, ['hot dog']);
    expect(q.words, ['bun']);
    expect(q.excluded, ['cold']);
    expect(q.prefixes, ['sauc']);
    expect(GlossQuery.looksLikeOperators('"hot dog" bun -cold sauc*'), isTrue);
    expect(GlossQuery.looksLikeOperators('dog -hot'), isTrue);
    expect(GlossQuery.looksLikeOperators('-hot dog'), isTrue);
    expect(GlossQuery.looksLikeOperators('artific*'), isTrue);
    expect(GlossQuery.looksLikeOperators('人*'), isFalse);
  });

  test('rows and glosses are matched', () {
    final q = GlossQuery.parse('"hot dog" -cold sauc*');
    expect(q.admits(['hot', 'dog', 'sauce', 'bun']), isTrue);
    expect(q.admits(['hot', 'dog', 'bun']), isFalse);
    expect(q.admits(['hot', 'dog', 'sauce', 'cold']), isFalse);
    expect(q.matchesGloss('hot dog with sauce'), isTrue);
    expect(q.matchesGloss('dog hot sauce'), isFalse);
    expect(q.matchesGloss('hot dogs with sauce'), isFalse);
  });

  test('a prefix alone', () {
    final q = GlossQuery.parse('artific*');
    expect(q.isEmpty, isFalse);
    expect(q.requiredWords, isEmpty);
    expect(q.matchesGloss('artificial human'), isTrue);
    expect(q.matchesGloss('art'), isFalse);
  });
}
