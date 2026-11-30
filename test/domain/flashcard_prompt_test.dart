import 'dart:convert';

import 'package:flashcards2/domain/ai/flashcard_prompt.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parse — the happy path', () {
    test('reads a clean response', () {
      final result = FlashcardPrompt.parse(
        '{"cards":[{"front":"Q1","back":"A1"},{"front":"Q2","back":"A2"}]}',
      );
      expect(result.drafts, <CardDraft>[
        const CardDraft(front: 'Q1', back: 'A1'),
        const CardDraft(front: 'Q2', back: 'A2'),
      ]);
      expect(result.dropped, 0);
      expect(result.error, isNull);
    });

    test('an empty array is a valid answer, not an error', () {
      final result = FlashcardPrompt.parse('{"cards":[]}');
      expect(result.drafts, isEmpty);
      expect(result.dropped, 0);
      expect(
        result.error,
        contains('nothing worth memorising'),
        reason: 'an empty result is legitimate and should say so plainly',
      );
    });

    test('preserves LaTeX verbatim when properly escaped', () {
      // Built with jsonEncode so the escaping under test is the only escaping:
      // a model that correctly doubled its backslashes.
      final body = jsonEncode({
        'cards': [
          {'front': r'Solve $\frac{1}{2}$', 'back': r'$0.5$'},
        ],
      });
      final result = FlashcardPrompt.parse(body);

      expect(result.drafts.single.front, r'Solve $\frac{1}{2}$');
      expect(result.drafts.single.back, r'$0.5$');
    });

    test('repairs LaTeX a model left unescaped', () {
      // The realistic failure: the model obeyed "preserve LaTeX exactly" and
      // emitted a bare backslash. Left alone, \frac decodes to a form feed
      // followed by "rac".
      const body =
          r'{"cards":[{"front":"Solve $\frac{1}{2}$","back":"$0.5$"}]}';
      final result = FlashcardPrompt.parse(body);

      expect(
        result.drafts.single.front,
        r'Solve $\frac{1}{2}$',
        reason: 'a bare backslash-f must survive as LaTeX, not a control char',
      );
    });

    test('repairs every command whose name collides with a JSON escape', () {
      // \f \t \b \n \r \u are JSON escapes; each of these would otherwise
      // decode to a control character or, for \u, break the document entirely.
      const commands = <String>[
        'frac',
        'forall',
        'times',
        'theta',
        'beta',
        'nu',
        'rho',
        'underline',
        'rightarrow',
        'uparrow',
        'because',
      ];
      for (final name in commands) {
        final latex = '\\$name';
        final body = '{"cards":[{"front":"\$$latex\$","back":"A"}]}';
        final result = FlashcardPrompt.parse(body);
        expect(
          result.drafts.single.front,
          '\$$latex\$',
          reason: 'failed to repair \\$name',
        );
      }
    });

    test('repairs commands that no hand-written list would contain', () {
      // Regression guard for the blocklist that used to live here. It covered
      // ~70 names, and these were not among them: \int, \sqrt and \alpha are
      // routine in real notes, and each one made the ENTIRE batch fail to
      // parse.
      // \bar and \bmod are worse — they parsed, silently losing the backslash.
      const commands = <String>[
        'int',
        'sqrt',
        'alpha',
        'gamma',
        'delta',
        'lambda',
        'sigma',
        'omega',
        'infty',
        'partial',
        'lim',
        'sum',
        'prod',
        'bar',
        'bmod',
        'bullet',
        'label',
        'underbrace',
      ];
      for (final name in commands) {
        final body = '{"cards":[{"front":"a","back":"\$$name\$"}]}';
        final result = FlashcardPrompt.parse(body);
        expect(
          result.drafts.single.back,
          '\$$name\$',
          reason:
              '\$$name must survive as LaTeX; a blocklist would have lost it',
        );
      }
    });

    test('repairs LaTeX punctuation that JSON rejects outright', () {
      // None of these are valid JSON escapes, so the whole document used to
      // become unparseable.
      const cases = <String, String>{
        r'\,': ',',
        r'\;': ';',
        r'\{': '{',
        r'\}': '}',
        r'\%': '%',
        r'\&': '&',
        r'\#': '#',
      };
      cases.forEach((latex, punctuation) {
        // Built with jsonEncode so the `$` delimiters in the fixture cannot be
        // mistaken for Dart interpolation.
        final body = jsonEncode({
          'cards': [
            {'front': 'a', 'back': 'x$latex'},
          ],
        });
        final result = FlashcardPrompt.parse(body);
        expect(result.drafts.single.front, 'a');
        // The value must be the LaTeX itself: `x` then backslash then the
        // punctuation. `latex` already carries its backslash, so interpolating
        // it is the whole expectation.
        expect(
          result.drafts.single.back,
          'x$latex',
          reason: '$latex must survive as literal LaTeX ($punctuation)',
        );
      });
    });

    test('does not corrupt a genuine JSON escape', () {
      // A real newline the model intended, not a LaTeX command.
      final body = jsonEncode({
        'cards': [
          {'front': 'line one\nline two', 'back': 'A'},
        ],
      });
      final result = FlashcardPrompt.parse(body);
      expect(result.drafts.single.front, 'line one\nline two');
    });

    test('a real newline stays a newline, not literal backslash-n', () {
      // Guards the second regression found by probing. An earlier rule treated
      // "a letter run after the backslash" as proof of LaTeX, and the run here
      // is `nline` — a newline followed by the word "line", not a command. It
      // doubled the backslash, so the card showed a literal `\n` to the learner
      // while still parsing successfully.
      final body = jsonEncode({
        'cards': [
          {'front': 'line1\nline2', 'back': 'A'},
        ],
      });
      final result = FlashcardPrompt.parse(body);
      final front = result.drafts.single.front;

      expect(
        front.codeUnits.contains(0x0A),
        isTrue,
        reason: 'the newline must be a real newline character',
      );
      expect(
        front.contains(r'\'),
        isFalse,
        reason: 'no literal backslash may remain',
      );
    });

    test('a real tab and carriage return survive in prose', () {
      final body = jsonEncode({
        'cards': [
          {'front': 'c1\tc2', 'back': 'r1\rr2'},
        ],
      });
      final result = FlashcardPrompt.parse(body);
      expect(result.drafts.single.front.codeUnits, contains(0x09));
      expect(result.drafts.single.back.codeUnits, contains(0x0D));
    });

    test('a newline/tab inside math is treated as a command', () {
      // Opposite bias inside `$...$`, where `\nu`, `\to` and `\tan` live.
      const body = r'{"cards":[{"front":"a","back":"$\nu$"}]}';
      expect(FlashcardPrompt.parse(body).drafts.single.back, r'$\nu$');

      const to = r'{"cards":[{"front":"a","back":"$x\to y$"}]}';
      expect(FlashcardPrompt.parse(to).drafts.single.back, r'$x\to y$');

      const display = r'{"cards":[{"front":"a","back":"$$\theta$$"}]}';
      expect(FlashcardPrompt.parse(display).drafts.single.back, r'$$\theta$$');
    });

    test(r'normalizes inline \(...\) and display \[...\] delimiters', () {
      // Unescaped delimiters as emitted by models ignoring JSON escaping.
      const unescaped =
          r'{"cards":[{"front":"What is \(\delta\)?","back":"\[\frac{a}{b}\]"}]}';
      final unescapedResult = FlashcardPrompt.parse(unescaped);
      expect(unescapedResult.drafts.single.front, r'What is $\delta$?');
      expect(unescapedResult.drafts.single.back, r'$$\frac{a}{b}$$');

      // Properly JSON-escaped delimiters.
      final escaped = jsonEncode({
        'cards': [
          {'front': r'Find \(\alpha\)', 'back': r'\[x^2\]'},
        ],
      });
      final escapedResult = FlashcardPrompt.parse(escaped);
      expect(escapedResult.drafts.single.front, r'Find $\alpha$');
      expect(escapedResult.drafts.single.back, r'$$x^2$$');
    });

    test(r'protects \n/\t/\r commands inside \(...\) and \[...\]', () {
      const body =
          r'{"cards":[{"front":"\(\theta\) and \(\nu\)","back":"\[x \times y\]"}]}';
      final result = FlashcardPrompt.parse(body);
      expect(result.drafts.single.front, r'$\theta$ and $\nu$');
      expect(result.drafts.single.back, r'$$x \times y$$');
    });

    test('preserves JSON punctuation escapes untouched', () {
      // `\"` is a COMPLETE JSON escape. Doubling it terminates the string early
      // and breaks the document — a regression introduced and then caught by
      // probing while replacing the command list.
      final body = jsonEncode({
        'cards': [
          {'front': 'He said "hi"', 'back': r'a\b/c'},
        ],
      });
      final result = FlashcardPrompt.parse(body);
      expect(result.drafts.single.front, 'He said "hi"');
      expect(result.drafts.single.back, r'a\b/c');
    });

    test('preserves a unicode escape', () {
      final body = jsonEncode({
        'cards': [
          {'front': 'café', 'back': 'A'},
        ],
      });
      expect(FlashcardPrompt.parse(body).drafts.single.front, 'café');
    });
  });

  group('parse — tolerating real model output', () {
    test('unwraps a Markdown code fence', () {
      final result = FlashcardPrompt.parse(
        '```json\n{"cards":[{"front":"Q","back":"A"}]}\n```',
      );
      expect(result.drafts, hasLength(1));
      expect(result.error, isNull);
    });

    test('unwraps a fence with no language tag', () {
      final result = FlashcardPrompt.parse(
        '```\n{"cards":[{"front":"Q","back":"A"}]}\n```',
      );
      expect(result.drafts, hasLength(1));
    });

    test('ignores prose before the JSON', () {
      final result = FlashcardPrompt.parse(
        'Sure! Here are the cards:\n{"cards":[{"front":"Q","back":"A"}]}',
      );
      expect(result.drafts, hasLength(1));
    });

    test('ignores prose after the JSON', () {
      final result = FlashcardPrompt.parse(
        '{"cards":[{"front":"Q","back":"A"}]}\n\nLet me know if you want more!',
      );
      expect(result.drafts, hasLength(1));
    });

    test('prose containing a brace does not corrupt the slice', () {
      // The naive "first { to last }" approach fails here; the balanced scan
      // must not.
      final result = FlashcardPrompt.parse(
        'Here { is } some { noise }\n{"cards":[{"front":"Q","back":"A"}]}',
      );
      expect(result.drafts, hasLength(1));
      expect(result.drafts.single.front, 'Q');
    });

    test('a brace inside a string value does not end the object early', () {
      final result = FlashcardPrompt.parse(
        '{"cards":[{"front":"What is {x}?","back":"A set"}]}',
      );
      expect(result.drafts.single.front, 'What is {x}?');
    });

    test('an escaped quote inside a string survives', () {
      final result = FlashcardPrompt.parse(
        r'{"cards":[{"front":"He said \"hi\"","back":"A"}]}',
      );
      expect(result.drafts.single.front, 'He said "hi"');
    });
  });

  group('parse — partial failure', () {
    test('one malformed entry costs one card, not the batch', () {
      final result = FlashcardPrompt.parse(
        '{"cards":['
        '{"front":"Q1","back":"A1"},'
        '{"front":123,"back":"A2"},'
        '{"front":"Q3","back":"A3"}]}',
      );
      expect(result.drafts, hasLength(2));
      expect(result.dropped, 1);
      expect(
        result.error,
        isNull,
        reason: 'the batch succeeded even though one entry did not',
      );
    });

    test('an entry missing a field is dropped and counted', () {
      final result = FlashcardPrompt.parse(
        '{"cards":[{"front":"Q"},{"front":"Q2","back":"A2"}]}',
      );
      expect(result.drafts, hasLength(1));
      expect(result.dropped, 1);
    });

    test('an entry with an empty side is dropped', () {
      final result = FlashcardPrompt.parse(
        '{"cards":[{"front":"   ","back":"A"}, '
        '{"front":"Q2","back":"A2"}]}',
      );
      expect(result.drafts, hasLength(1));
      expect(result.dropped, 1);
    });

    test('a non-object entry is dropped rather than throwing', () {
      final result = FlashcardPrompt.parse(
        '{"cards":["nonsense",42,null,{"front":"Q","back":"A"}]}',
      );
      expect(result.drafts, hasLength(1));
      expect(result.dropped, 3);
    });

    test('all entries bad reports the count', () {
      final result = FlashcardPrompt.parse(
        '{"cards":[{"front":"Q"},{"back":"A"}]}',
      );
      expect(result.drafts, isEmpty);
      expect(result.dropped, 2);
      expect(result.error, contains('2 unusable'));
    });
  });

  group('parse — hard failures', () {
    test('a non-JSON body is reported, not thrown', () {
      final result = FlashcardPrompt.parse('I cannot help with that.');
      expect(result.drafts, isEmpty);
      expect(result.error, isNotNull);
    });

    test('a truncated object is reported', () {
      final result = FlashcardPrompt.parse('{"cards":[{"front":"Q","back"');
      expect(result.drafts, isEmpty);
      expect(result.error, isNotNull);
    });

    test('a JSON array instead of an object is reported', () {
      final result = FlashcardPrompt.parse('[{"front":"Q","back":"A"}]');
      expect(result.drafts, isEmpty);
      expect(result.error, isNotNull);
    });

    test('a missing cards key is reported', () {
      final result = FlashcardPrompt.parse('{"flashcards":[]}');
      expect(result.drafts, isEmpty);
      expect(result.error, contains('cards'));
    });

    test('an empty body is reported', () {
      final result = FlashcardPrompt.parse('');
      expect(result.drafts, isEmpty);
      expect(result.error, isNotNull);
    });

    test('parse never throws, whatever it is handed', () {
      const inputs = <String>[
        '',
        '   ',
        '{',
        '}',
        '{}',
        'null',
        '"a string"',
        '{"cards":"not a list"}',
        '{"cards":null}',
        '{"cards":[{"front":null,"back":null}]}',
      ];
      for (final input in inputs) {
        expect(
          () => FlashcardPrompt.parse(input),
          returnsNormally,
          reason: 'threw on input: $input',
        );
      }
    });
  });
}
