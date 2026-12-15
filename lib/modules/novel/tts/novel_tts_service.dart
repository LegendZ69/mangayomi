import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter_tts/flutter_tts.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:html/dom.dart' as dom;

enum TtsState { stopped, playing, paused }

/// Word-level progress info emitted during TTS playback.
class TtsWordProgress {
  final int paragraphIndex;
  final int startOffset;
  final int endOffset;
  final String word;
  const TtsWordProgress({
    required this.paragraphIndex,
    required this.startOffset,
    required this.endOffset,
    required this.word,
  });
}

class NovelTtsService {
  NovelTtsService._();
  static final NovelTtsService instance = NovelTtsService._();
  static const _manualInterruptionWindow = Duration(milliseconds: 500);
  bool get isSupported => !Platform.isLinux;
  bool get _isSupported => isSupported;

  FlutterTts? _flutterTts;
  final _stateController = StreamController<TtsState>.broadcast();
  final _paragraphIndexController = StreamController<int>.broadcast();
  final _wordProgressController = StreamController<TtsWordProgress>.broadcast();

  Stream<TtsState> get stateStream => _stateController.stream;
  Stream<int> get paragraphIndexStream => _paragraphIndexController.stream;
  Stream<TtsWordProgress> get wordProgressStream =>
      _wordProgressController.stream;

  TtsState _state = TtsState.stopped;
  TtsState get state => _state;

  List<String> _paragraphs = [];
  List<String> get paragraphs => _paragraphs;

  int _currentIndex = 0;
  int get currentIndex => _currentIndex;
  int _currentWordStart = -1;
  int _currentWordEnd = -1;
  int _resumeOffset = 0;
  int _currentUtteranceOffset = 0;
  bool _pausedNatively = false;

  double _speed = 0.5;
  double _pitch = 1.0;
  String? _language;
  DateTime? _manualInterruptionUntil;

  /// Whether the engine has begun an utterance since the last manual stop.
  /// A completion before it is the stopped one's; after it, the new one's,
  /// which a short line ("Yes.") reaches well within the window.
  bool _startedSinceInterruption = false;

  /// Bumped by [stop] and by each [speak]: a [speak] still waiting on the
  /// engine when either lands gives up instead of starting after it.
  int _speakGeneration = 0;

  Future<void> _ensureInitialized() async {
    if (!_isSupported) return;
    if (_flutterTts != null) return;
    // Only assigned on full success below, so a failed init can be retried
    // instead of leaving _flutterTts non-null with nothing wired up.
    final tts = FlutterTts();
    try {
      tts.setStartHandler(() => _startedSinceInterruption = true);
      // Android reports a resume after its pause (a stop) as a continue.
      tts.setContinueHandler(() => _startedSinceInterruption = true);

      tts.setCompletionHandler(() {
        if (_isManualInterruptionActive && !_startedSinceInterruption) return;
        _onParagraphComplete();
      });

      tts.setCancelHandler(() {
        if (_isManualInterruptionActive) return;
        _setState(TtsState.stopped);
      });

      tts.setErrorHandler((msg) {
        _setState(TtsState.stopped);
      });

      tts.setProgressHandler((
        String text,
        int startOffset,
        int endOffset,
        String word,
      ) {
        if (_state == TtsState.playing) {
          final absoluteStart = startOffset + _currentUtteranceOffset;
          final absoluteEnd = endOffset + _currentUtteranceOffset;
          _currentWordStart = absoluteStart;
          _currentWordEnd = absoluteEnd;
          _wordProgressController.add(
            TtsWordProgress(
              paragraphIndex: _currentIndex,
              startOffset: absoluteStart,
              endOffset: absoluteEnd,
              word: word,
            ),
          );
        }
      });

      await tts.awaitSpeakCompletion(true);
      _flutterTts = tts;
    } catch (_) {
      _flutterTts = null;
      rethrow;
    }
  }

  void _setState(TtsState s) {
    _state = s;
    _stateController.add(s);
  }

  bool get _isManualInterruptionActive {
    final until = _manualInterruptionUntil;
    return until != null && DateTime.now().isBefore(until);
  }

  void _markManualInterruption() {
    _manualInterruptionUntil = DateTime.now().add(_manualInterruptionWindow);
    _startedSinceInterruption = false;
  }

  Future<void> _stopCurrentUtterance() async {
    if (!_isSupported) return;
    _markManualInterruption();
    await _flutterTts?.stop();
  }

  void _emitIndex(int i) {
    _currentIndex = i;
    _paragraphIndexController.add(i);
  }

  void _resetWordProgress() {
    _currentWordStart = -1;
    _currentWordEnd = -1;
    _resumeOffset = 0;
    _currentUtteranceOffset = 0;
    _pausedNatively = false;
  }

  static const _blockTags = {
    'p',
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
    'li',
    'blockquote',
    'div',
  };

  /// Marks the spans [_wrapLooseText] makes, which are paragraphs too.
  static const _unitAttribute = 'data-tts-unit';

  static const _blockSelector =
      'p, h1, h2, h3, h4, h5, h6, li, blockquote, div, span[$_unitAttribute]';

  List<String> extractParagraphs(String htmlContent) {
    final doc = html_parser.parse(htmlContent);
    final body = doc.body;
    if (body == null) return [];

    final text = body.text.trim();
    if (text.isEmpty) return [];

    _wrapLooseText(body);
    final blocks = _getLeafBlocks(body);
    final paragraphs = <String>[];
    for (final block in blocks) {
      final t = block.text.trim();
      if (t.isNotEmpty) {
        paragraphs.add(t);
      }
    }

    // Fallback: if no block elements found, split by newlines
    if (paragraphs.isEmpty) {
      for (final line in text.split(RegExp(r'\n+'))) {
        final trimmed = line.trim();
        if (trimmed.isNotEmpty) {
          paragraphs.add(trimmed);
        }
      }
    }

    return paragraphs;
  }

  Future<void> setSpeed(double speed) async {
    _speed = speed;
    if (!_isSupported) return;
    await _ensureInitialized();
    await _flutterTts!.setSpeechRate(speed);
  }

  Future<void> setPitch(double pitch) async {
    _pitch = pitch;
    if (!_isSupported) return;
    await _ensureInitialized();
    await _flutterTts!.setPitch(pitch);
  }

  Future<void> setLanguage(String language) async {
    _language = language;
    if (!_isSupported) return;
    await _ensureInitialized();
    await _flutterTts!.setLanguage(language);
  }

  /// Back to the device's language. The engine keeps the last one it was
  /// given, so forgetting ours alone went on speaking it until a restart.
  Future<void> clearLanguage() async {
    _language = null;
    if (!_isSupported) return;
    await _ensureInitialized();
    final locale = PlatformDispatcher.instance.locale;
    final result = await _flutterTts!.setLanguage(locale.toLanguageTag());
    // A region the engine has no voice for: the language alone.
    if (result != 1) await _flutterTts!.setLanguage(locale.languageCode);
  }

  Future<void> setVoice(Map<String, String> voice) async {
    if (!_isSupported) return;
    await _ensureInitialized();
    await _flutterTts!.setVoice(voice);
  }

  Future<List<dynamic>> getLanguages() async {
    if (!_isSupported) return [];
    await _ensureInitialized();
    return await _flutterTts!.getLanguages;
  }

  Future<List<dynamic>> getVoices() async {
    if (!_isSupported) return [];
    await _ensureInitialized();
    return await _flutterTts!.getVoices;
  }

  Future<void> speak(
    String htmlContent, {
    int startIndex = 0,
    int startOffset = 0,
  }) async {
    if (!_isSupported) {
      _paragraphs = [];
      _currentIndex = 0;
      _resetWordProgress();
      _setState(TtsState.stopped);
      return;
    }
    final generation = ++_speakGeneration;
    await _ensureInitialized();
    if (generation != _speakGeneration) return;
    _paragraphs = extractParagraphs(htmlContent);
    if (_paragraphs.isEmpty) return;

    _currentIndex = startIndex.clamp(0, _paragraphs.length - 1);
    _resetWordProgress();
    _resumeOffset = startOffset.clamp(0, _paragraphs[_currentIndex].length);
    _currentWordStart = _resumeOffset;
    _currentWordEnd = _resumeOffset;
    _currentUtteranceOffset = 0;

    await _flutterTts!.setSpeechRate(_speed);
    await _flutterTts!.setPitch(_pitch);
    if (_language != null) {
      await _flutterTts!.setLanguage(_language!);
    }
    // Stopped (the reader closed, the bar toggled off) while the engine was
    // set up: nothing is left to stop what would start now.
    if (generation != _speakGeneration) return;

    _setState(TtsState.playing);
    _emitIndex(_currentIndex);
    await _speakCurrent();
  }

  Future<void> _speakCurrent({int? fromOffset}) async {
    if (!_isSupported) return;
    if (_currentIndex >= _paragraphs.length) {
      _setState(TtsState.stopped);
      return;
    }
    if (_state != TtsState.playing) return;

    final paragraph = _paragraphs[_currentIndex];
    final startOffset = (fromOffset ?? _resumeOffset).clamp(
      0,
      paragraph.length,
    );
    if (startOffset >= paragraph.length) {
      _onParagraphComplete();
      return;
    }

    _currentUtteranceOffset = startOffset;
    _resumeOffset = startOffset;
    try {
      await _flutterTts!.speak(paragraph.substring(startOffset));
    } catch (_) {
      // Without this, a failed platform-channel call leaves state stuck at
      // playing forever, since no completion/error callback fires for it.
      _setState(TtsState.stopped);
      rethrow;
    }
  }

  void _onParagraphComplete() {
    if (_state != TtsState.playing) return;
    if (_currentIndex < _paragraphs.length - 1) {
      _currentIndex++;
      _resetWordProgress();
      _emitIndex(_currentIndex);
      _speakCurrent();
    } else {
      _setState(TtsState.stopped);
    }
  }

  Future<void> pause() async {
    if (!_isSupported) return;
    if (_state == TtsState.playing) {
      if (_currentWordStart >= 0) {
        _resumeOffset = _currentWordStart;
      } else if (_currentWordEnd >= 0) {
        _resumeOffset = _currentWordEnd;
      }

      final result = await _flutterTts?.pause();
      _setState(TtsState.paused);
      _pausedNatively = result == 1;

      if (!_pausedNatively) {
        await _stopCurrentUtterance();
      }
    }
  }

  Future<void> resume() async {
    if (!_isSupported) return;
    if (_state == TtsState.paused && _paragraphs.isNotEmpty) {
      _setState(TtsState.playing);
      _emitIndex(_currentIndex);
      if (_pausedNatively) {
        // flutter_tts resumes native paused speech when speak() is called
        // with the same text on Android, iOS and macOS.
        _pausedNatively = false;
        await _flutterTts!.speak(_paragraphs[_currentIndex]);
      } else {
        await _speakCurrent(fromOffset: _resumeOffset);
      }
    }
  }

  Future<void> stop() async {
    _speakGeneration++;
    _setState(TtsState.stopped);
    _currentIndex = 0;
    _resetWordProgress();
    _emitIndex(0);
    if (!_isSupported) {
      _paragraphs = [];
      return;
    }
    await _stopCurrentUtterance();
  }

  Future<void> skipNext() async {
    if (!_isSupported) return;
    if (_currentIndex < _paragraphs.length - 1) {
      await _stopCurrentUtterance();
      _currentIndex++;
      _resetWordProgress();
      _emitIndex(_currentIndex);
      if (_state == TtsState.playing) {
        await _speakCurrent();
      }
    }
  }

  Future<void> skipPrevious() async {
    if (!_isSupported) return;
    if (_currentIndex > 0) {
      await _stopCurrentUtterance();
      _currentIndex--;
      _resetWordProgress();
      _emitIndex(_currentIndex);
      if (_state == TtsState.playing) {
        await _speakCurrent();
      }
    }
  }

  Future<void> jumpTo(int index) async {
    if (!_isSupported) return;
    if (index >= 0 && index < _paragraphs.length) {
      await _stopCurrentUtterance();
      _currentIndex = index;
      _resetWordProgress();
      _emitIndex(_currentIndex);
      if (_state == TtsState.playing) {
        await _speakCurrent();
      }
    }
  }

  Future<void> dispose() async {
    _speakGeneration++;
    _setState(TtsState.stopped);
    if (!_isSupported) {
      _paragraphs = [];
      _currentIndex = 0;
      _resetWordProgress();
      return;
    }
    await _flutterTts?.stop();
    _paragraphs = [];
    _currentIndex = 0;
    _resetWordProgress();
  }

  /// Returns the same HTML with `data-tts-index` on every readable block,
  /// `data-tts-active="true"` on the active paragraph, and an inline
  /// `<span data-tts-word="true">` around the word at [wordStart]..[wordEnd]
  /// within the active paragraph. Also returns the total block count.
  (String, int) highlightHtml(
    String htmlContent,
    int activeIndex, {
    int wordStart = -1,
    int wordEnd = -1,
  }) {
    final doc = html_parser.parse(htmlContent);
    final body = doc.body;
    if (body == null) return (htmlContent, 0);

    // The same paragraphs as [extractParagraphs], so the indices agree.
    _wrapLooseText(body);
    final blocks = _getReadableBlocks(body);
    if (blocks.isEmpty) return (htmlContent, 0);

    for (int i = 0; i < blocks.length; i++) {
      blocks[i].attributes['data-tts-index'] = '$i';
      if (i == activeIndex) {
        blocks[i].attributes['data-tts-active'] = 'true';
        // Inject word-level highlight if offsets are valid.
        if (wordStart >= 0 && wordEnd > wordStart) {
          _highlightWordInElement(blocks[i], wordStart, wordEnd);
        }
      } else {
        blocks[i].attributes.remove('data-tts-active');
      }
    }

    return (doc.outerHtml, blocks.length);
  }

  /// Walk the text nodes of [element] and wrap the character range
  /// [startOffset]..[endOffset] (in plain-text coordinates) with a
  /// `<span data-tts-word="true">`.
  void _highlightWordInElement(
    dom.Element element,
    int startOffset,
    int endOffset,
  ) {
    final textNodes = <dom.Text>[];
    _collectTextNodes(element, textNodes);

    // Account for leading whitespace trimmed in extractParagraphs.
    final fullText = element.text;
    final trimmedText = fullText.trimLeft();
    final leadingOffset = fullText.length - trimmedText.length;
    final adjStart = startOffset + leadingOffset;
    final adjEnd = endOffset + leadingOffset;

    int currentOffset = 0;
    for (final textNode in textNodes) {
      final nodeText = textNode.text;
      final nodeStart = currentOffset;
      final nodeEnd = currentOffset + nodeText.length;

      // Check whether the word range overlaps this text node.
      if (adjStart < nodeEnd && adjEnd > nodeStart) {
        final localStart = math.max(0, adjStart - nodeStart);
        final localEnd = math.min(nodeText.length, adjEnd - nodeStart);

        final before = nodeText.substring(0, localStart);
        final word = nodeText.substring(localStart, localEnd);
        final after = nodeText.substring(localEnd);

        final parent = textNode.parent;
        if (parent == null) {
          currentOffset = nodeEnd;
          continue;
        }

        final idx = parent.nodes.indexOf(textNode);
        parent.nodes.removeAt(idx);

        int insertAt = idx;
        if (before.isNotEmpty) {
          parent.nodes.insert(insertAt, dom.Text(before));
          insertAt++;
        }

        final span = dom.Element.tag('span');
        span.attributes['data-tts-word'] = 'true';
        span.append(dom.Text(word));
        parent.nodes.insert(insertAt, span);
        insertAt++;

        if (after.isNotEmpty) {
          parent.nodes.insert(insertAt, dom.Text(after));
        }

        // If the word is fully within this node we're done;
        // otherwise continue to wrap remaining nodes.
        if (adjEnd <= nodeEnd) break;
      }

      currentOffset = nodeEnd;
    }
  }

  /// Recursively collect all [dom.Text] nodes under [node] in DOM order.
  void _collectTextNodes(dom.Node node, List<dom.Text> result) {
    if (node is dom.Text) {
      result.add(node);
    } else {
      for (final child in node.nodes.toList()) {
        _collectTextNodes(child, result);
      }
    }
  }

  List<dom.Element> _getReadableBlocks(dom.Element root) {
    return _getLeafBlocks(root);
  }

  /// Wraps each run of text beside a `<br>` or a child block in a span of
  /// its own, inline so the page looks the same. Without it, a chapter of
  /// bare text and `<br>`s, inside the reader's wrapper div, was one
  /// paragraph (too long for Android's engine to speak at all), and text
  /// beside `<p>`s was never read.
  void _wrapLooseText(dom.Element root) {
    bool isBlock(dom.Node node) =>
        node is dom.Element &&
        (_blockTags.contains(node.localName) ||
            node.querySelector(_blockSelector) != null);
    bool splitsRuns(dom.Node node) =>
        isBlock(node) || (node is dom.Element && node.localName == 'br');

    for (final container in [root, ...root.querySelectorAll(_blockSelector)]) {
      final nodes = container.nodes.toList();
      if (!nodes.any(splitsRuns)) continue;
      var run = <dom.Node>[];
      void flush() {
        if (run.any((node) => (node.text ?? '').trim().isNotEmpty)) {
          final unit = dom.Element.tag('span')..attributes[_unitAttribute] = '';
          container.insertBefore(unit, run.first);
          for (final node in run) {
            unit.append(node);
          }
        }
        run = [];
      }

      for (final node in nodes) {
        if (splitsRuns(node)) {
          flush();
        } else {
          run.add(node);
        }
      }
      flush();
    }
  }

  /// Return only "leaf" block elements — blocks that don't contain other
  /// matching block children with text. This prevents a wrapper `<div>`
  /// from being treated as a single paragraph covering the whole chapter.
  List<dom.Element> _getLeafBlocks(dom.Element root) {
    final all = root.querySelectorAll(_blockSelector);
    final allSet = all.toSet();
    final blocks = <dom.Element>[];
    for (final el in all) {
      final t = el.text.trim();
      if (t.isEmpty) continue;
      // Skip this element if it has a descendant block that also has text.
      final childBlocks = el.querySelectorAll(_blockSelector);
      final hasChildBlock = childBlocks.any(
        (child) =>
            child != el &&
            allSet.contains(child) &&
            child.text.trim().isNotEmpty,
      );
      if (!hasChildBlock) {
        blocks.add(el);
      }
    }
    return blocks;
  }
}
