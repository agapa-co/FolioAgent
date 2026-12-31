import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:folio_agent/domain/errors.dart';

/// Tokenizer algorithm parsed from HuggingFace `tokenizer.json` or `vocab.txt`.
enum OnnxTokenizerKind { wordPiece, unigram, bpe }

/// Single tokenized sequence ready for transformer ONNX inference.
class EncodedSequence {
  final List<int> inputIds;
  final List<int> attentionMask;
  final List<int> tokenTypeIds;

  const EncodedSequence({required this.inputIds, required this.attentionMask, required this.tokenTypeIds});

  int get length => inputIds.length;
}

/// Padded batch tensors ready to feed directly into an ONNX Runtime session.
class EncodedBatch {
  final int batchSize;
  final int sequenceLength;
  final Int64List inputIds;
  final Int64List attentionMask;
  final Int64List tokenTypeIds;

  const EncodedBatch({
    required this.batchSize,
    required this.sequenceLength,
    required this.inputIds,
    required this.attentionMask,
    required this.tokenTypeIds,
  });

  List<int> get shape => [batchSize, sequenceLength];
}

/// Pure-Dart offline transformer tokenizer supporting WordPiece (BERT/MiniLM/BGE),
/// SentencePiece Unigram with exact Viterbi segmentation (Multilingual E5 / XLM-RoBERTa),
/// and BPE (`tokenizer.json` + `vocab.txt` fallback).
class OnnxTokenizer {
  final OnnxTokenizerKind kind;
  final Map<String, int> _vocab;
  final Map<String, double> _unigramScores;
  final Map<String, int> _bpeMergeRanks;
  final int _maxPieceLength;

  final int clsTokenId;
  final int sepTokenId;
  final int padTokenId;
  final int unkTokenId;

  /// Whether sentence pairs use two separator tokens (`<s> A </s></s> B </s>`, XLM-RoBERTa/E5)
  /// instead of single `[SEP]` (`[CLS] A [SEP] B [SEP]`, BERT/WordPiece).
  final bool doubleSeparatorPairs;

  final String continuingSubwordPrefix;
  final String metaspaceReplacement;
  final bool lowercase;
  final bool stripAccents;
  final bool useMetaspace;
  final int maxInputCharsPerWord;

  OnnxTokenizer._({
    required this.kind,
    required Map<String, int> vocab,
    Map<String, double> unigramScores = const {},
    Map<String, int> bpeMergeRanks = const {},
    required int maxPieceLength,
    required this.clsTokenId,
    required this.sepTokenId,
    required this.padTokenId,
    required this.unkTokenId,
    required this.doubleSeparatorPairs,
    this.continuingSubwordPrefix = '##',
    this.metaspaceReplacement = '\u2581',
    this.lowercase = false,
    this.stripAccents = false,
    this.useMetaspace = false,
    this.maxInputCharsPerWord = 100,
  }) : _vocab = vocab,
       _unigramScores = unigramScores,
       _bpeMergeRanks = bpeMergeRanks,
       _maxPieceLength = maxPieceLength;

  int get vocabSize => _vocab.length;

  /// Parses a HuggingFace `tokenizer.json` specification (WordPiece, Unigram, or BPE).
  factory OnnxTokenizer.fromTokenizerJson(String rawJson) {
    final Object? decoded;
    try {
      decoded = jsonDecode(rawJson);
    } catch (e) {
      throw ModelCompatibilityException('Tokenizer JSON is malformed and cannot be parsed: $e');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const ModelCompatibilityException('Tokenizer JSON root must be a JSON object.');
    }

    final model = decoded['model'];
    if (model is! Map<String, dynamic>) {
      throw const ModelCompatibilityException('Tokenizer JSON is missing the required "model" section.');
    }

    final modelType = (model['type'] as String? ?? '').toLowerCase();
    final normalizer = decoded['normalizer'];
    final preTokenizer = decoded['pre_tokenizer'];
    final postProcessor = decoded['post_processor'];
    final addedTokens = decoded['added_tokens'];

    final lowercase = _containsNormalizerFlag(normalizer, 'lowercase');
    final stripAccents = _containsNormalizerFlag(normalizer, 'strip_accents');
    final metaspaceChar = _extractMetaspaceReplacement(preTokenizer) ?? '\u2581';
    final hasMetaspace = _hasPreTokenizerType(preTokenizer, 'Metaspace');

    final vocab = <String, int>{};
    final unigramScores = <String, double>{};
    final bpeMergeRanks = <String, int>{};
    var maxPieceLen = 1;

    final OnnxTokenizerKind kind;
    var continuingPrefix = '##';
    var maxWordChars = 100;
    int? explicitUnkId;

    if (modelType == 'unigram' || (modelType.isEmpty && model['vocab'] is List)) {
      kind = OnnxTokenizerKind.unigram;
      final rawVocab = model['vocab'];
      if (rawVocab is! List || rawVocab.isEmpty) {
        throw const ModelCompatibilityException('Unigram tokenizer is missing its vocabulary list.');
      }
      explicitUnkId = (model['unk_id'] as num?)?.toInt();
      for (var i = 0; i < rawVocab.length; i++) {
        final entry = rawVocab[i];
        if (entry is List && entry.length >= 2) {
          final piece = '${entry[0]}';
          final score = (entry[1] as num?)?.toDouble() ?? -10.0;
          vocab[piece] = i;
          unigramScores[piece] = score;
          if (piece.length > maxPieceLen) maxPieceLen = piece.length;
        }
      }
    } else if (modelType == 'bpe' || model.containsKey('merges')) {
      kind = OnnxTokenizerKind.bpe;
      final rawVocab = model['vocab'];
      if (rawVocab is! Map || rawVocab.isEmpty) {
        throw const ModelCompatibilityException('BPE tokenizer is missing its vocabulary map.');
      }
      for (final entry in rawVocab.entries) {
        final piece = '${entry.key}';
        final id = (entry.value as num).toInt();
        vocab[piece] = id;
        if (piece.length > maxPieceLen) maxPieceLen = piece.length;
      }
      final rawMerges = model['merges'];
      if (rawMerges is List) {
        for (var i = 0; i < rawMerges.length; i++) {
          final merge = rawMerges[i];
          if (merge is String) {
            bpeMergeRanks[merge] = i;
          } else if (merge is List && merge.length == 2) {
            bpeMergeRanks['${merge[0]} ${merge[1]}'] = i;
          }
        }
      }
    } else {
      kind = OnnxTokenizerKind.wordPiece;
      continuingPrefix = (model['continuing_subword_prefix'] as String?) ?? '##';
      maxWordChars = (model['max_input_chars_per_word'] as num?)?.toInt() ?? 100;
      final rawVocab = model['vocab'];
      if (rawVocab is! Map || rawVocab.isEmpty) {
        throw const ModelCompatibilityException('WordPiece tokenizer is missing its vocabulary map.');
      }
      for (final entry in rawVocab.entries) {
        final piece = '${entry.key}';
        final id = (entry.value as num).toInt();
        vocab[piece] = id;
        if (piece.length > maxPieceLen) maxPieceLen = piece.length;
      }
    }

    // Merge special / added tokens so special IDs always resolve accurately.
    if (addedTokens is List) {
      for (final item in addedTokens) {
        if (item is Map<String, dynamic>) {
          final content = item['content'] as String?;
          final id = (item['id'] as num?)?.toInt();
          if (content != null && id != null) {
            vocab.putIfAbsent(content, () => id);
          }
        }
      }
    }

    final isRobertaStyle = _isRobertaPostProcessor(postProcessor) || (vocab.containsKey('<s>') && vocab.containsKey('</s>'));

    final clsId = _resolveTokenId(vocab, isRobertaStyle ? const ['<s>', '[CLS]'] : const ['[CLS]', '<s>'], fallback: 0);
    final sepId = _resolveTokenId(
      vocab,
      isRobertaStyle ? const ['</s>', '[SEP]'] : const ['[SEP]', '</s>'],
      fallback: vocab.length > 2 ? 2 : 0,
    );
    final padId = _resolveTokenId(vocab, const ['<pad>', '[PAD]', '<PAD>'], fallback: isRobertaStyle ? 1 : 0);
    final unkTokenName = model['unk_token'] as String?;
    final unkId =
        explicitUnkId ??
        _resolveTokenId(vocab, [
          ?unkTokenName,
          '<unk>',
          '[UNK]',
          '<UNK>',
        ], fallback: isRobertaStyle ? 3 : 100.clamp(0, math.max(0, vocab.length - 1)));

    return OnnxTokenizer._(
      kind: kind,
      vocab: vocab,
      unigramScores: unigramScores,
      bpeMergeRanks: bpeMergeRanks,
      maxPieceLength: maxPieceLen.clamp(1, 64),
      clsTokenId: clsId,
      sepTokenId: sepId,
      padTokenId: padId,
      unkTokenId: unkId,
      doubleSeparatorPairs: isRobertaStyle,
      continuingSubwordPrefix: continuingPrefix,
      metaspaceReplacement: metaspaceChar,
      lowercase: lowercase,
      stripAccents: stripAccents,
      useMetaspace: hasMetaspace || kind == OnnxTokenizerKind.unigram,
      maxInputCharsPerWord: maxWordChars,
    );
  }

  /// Parses a standard BERT/MiniLM `vocab.txt` (one token per line, 0-based index = ID).
  factory OnnxTokenizer.fromVocabTxt(String vocabContent, {bool lowercase = true, bool stripAccents = false}) {
    final lines = const LineSplitter().convert(vocabContent);
    final vocab = <String, int>{};
    var maxLen = 1;
    for (var i = 0; i < lines.length; i++) {
      final token = lines[i];
      if (token.isEmpty) continue;
      vocab[token] = i;
      if (token.length > maxLen) maxLen = token.length;
    }
    if (vocab.isEmpty) {
      throw const ModelCompatibilityException('Tokenizer vocab.txt is empty.');
    }

    return OnnxTokenizer._(
      kind: OnnxTokenizerKind.wordPiece,
      vocab: vocab,
      maxPieceLength: maxLen.clamp(1, 64),
      clsTokenId: _resolveTokenId(vocab, const ['[CLS]', '<s>'], fallback: 0),
      sepTokenId: _resolveTokenId(vocab, const ['[SEP]', '</s>'], fallback: 0),
      padTokenId: _resolveTokenId(vocab, const ['[PAD]', '<pad>'], fallback: 0),
      unkTokenId: _resolveTokenId(vocab, const ['[UNK]', '<unk>'], fallback: 0),
      doubleSeparatorPairs: false,
      lowercase: lowercase,
      stripAccents: stripAccents,
    );
  }

  /// Encodes a single text string into special-token-wrapped IDs truncated to [maxLength].
  EncodedSequence encode(String text, {int maxLength = 512}) {
    final safeMax = maxLength.clamp(4, 4096);
    final contentBudget = safeMax - 2;
    var tokenIds = _tokenizeToIds(text);
    if (tokenIds.length > contentBudget) {
      tokenIds = tokenIds.sublist(0, contentBudget);
    }

    final ids = <int>[clsTokenId, ...tokenIds, sepTokenId];
    final mask = List<int>.filled(ids.length, 1);
    final typeIds = List<int>.filled(ids.length, 0);
    return EncodedSequence(inputIds: ids, attentionMask: mask, tokenTypeIds: typeIds);
  }

  /// Encodes a `(query, passage)` sentence pair for cross-encoder reranker models.
  EncodedSequence encodePair(String query, String passage, {int maxLength = 512}) {
    final safeMax = maxLength.clamp(8, 4096);
    final specialCount = doubleSeparatorPairs ? 4 : 3;
    final budget = safeMax - specialCount;

    var idsA = _tokenizeToIds(query);
    var idsB = _tokenizeToIds(passage);

    // Longest-first truncation preserves both the full query and as much passage as fits.
    while (idsA.length + idsB.length > budget) {
      if (idsB.length >= idsA.length && idsB.isNotEmpty) {
        idsB = idsB.sublist(0, idsB.length - 1);
      } else if (idsA.isNotEmpty) {
        idsA = idsA.sublist(0, idsA.length - 1);
      } else {
        break;
      }
    }

    final ids = <int>[clsTokenId, ...idsA, sepTokenId, if (doubleSeparatorPairs) sepTokenId, ...idsB, sepTokenId];
    final mask = List<int>.filled(ids.length, 1);
    final typeIds = <int>[
      0,
      for (var i = 0; i < idsA.length; i++) 0,
      0,
      if (doubleSeparatorPairs) 0,
      for (var i = 0; i < idsB.length; i++) doubleSeparatorPairs ? 0 : 1,
      doubleSeparatorPairs ? 0 : 1,
    ];
    return EncodedSequence(inputIds: ids, attentionMask: mask, tokenTypeIds: typeIds);
  }

  /// Encodes and dynamically pads a batch of single sequences.
  EncodedBatch encodeBatch(List<String> texts, {int maxLength = 512}) {
    final sequences = [for (final text in texts) encode(text, maxLength: maxLength)];
    return _padBatch(sequences);
  }

  /// Encodes and dynamically pads a batch of `(query, passage)` pairs.
  EncodedBatch encodePairBatch(String query, List<String> passages, {int maxLength = 512}) {
    final sequences = [for (final passage in passages) encodePair(query, passage, maxLength: maxLength)];
    return _padBatch(sequences);
  }

  EncodedBatch _padBatch(List<EncodedSequence> sequences) {
    if (sequences.isEmpty) {
      return EncodedBatch(batchSize: 0, sequenceLength: 0, inputIds: Int64List(0), attentionMask: Int64List(0), tokenTypeIds: Int64List(0));
    }

    var seqLen = 0;
    for (final seq in sequences) {
      if (seq.length > seqLen) seqLen = seq.length;
    }

    final batchSize = sequences.length;
    final total = batchSize * seqLen;
    final inputIds = Int64List(total);
    final attentionMask = Int64List(total);
    final tokenTypeIds = Int64List(total);

    for (var b = 0; b < batchSize; b++) {
      final seq = sequences[b];
      final base = b * seqLen;
      for (var t = 0; t < seqLen; t++) {
        if (t < seq.length) {
          inputIds[base + t] = seq.inputIds[t];
          attentionMask[base + t] = seq.attentionMask[t];
          tokenTypeIds[base + t] = seq.tokenTypeIds[t];
        } else {
          inputIds[base + t] = padTokenId;
          attentionMask[base + t] = 0;
          tokenTypeIds[base + t] = 0;
        }
      }
    }

    return EncodedBatch(
      batchSize: batchSize,
      sequenceLength: seqLen,
      inputIds: inputIds,
      attentionMask: attentionMask,
      tokenTypeIds: tokenTypeIds,
    );
  }

  List<int> _tokenizeToIds(String raw) {
    var normalized = _normalizeText(raw);
    if (normalized.isEmpty) return const [];

    return switch (kind) {
      OnnxTokenizerKind.wordPiece => _tokenizeWordPiece(normalized),
      OnnxTokenizerKind.unigram => _tokenizeUnigram(normalized),
      OnnxTokenizerKind.bpe => _tokenizeBpe(normalized),
    };
  }

  String _normalizeText(String raw) {
    final buffer = StringBuffer();
    var lastWasSpace = true;

    for (final rune in raw.runes) {
      if (rune == 0 || rune == 0xFFFD || _isControlChar(rune)) continue;
      if (_isWhitespace(rune)) {
        if (!lastWasSpace) {
          buffer.writeCharCode(0x20);
          lastWasSpace = true;
        }
        continue;
      }
      if (stripAccents && _isCombiningDiacritic(rune)) continue;
      buffer.writeCharCode(rune);
      lastWasSpace = false;
    }

    var result = buffer.toString().trim();
    if (lowercase) {
      result = result.toLowerCase();
    }
    return result;
  }

  List<int> _tokenizeWordPiece(String text) {
    final preTokens = _bertPreTokenize(text);
    final ids = <int>[];

    for (final word in preTokens) {
      if (word.isEmpty) continue;
      if (word.length > maxInputCharsPerWord) {
        ids.add(unkTokenId);
        continue;
      }

      var start = 0;
      var matchedAll = true;
      final wordIds = <int>[];

      while (start < word.length) {
        var end = word.length;
        int? matchedId;

        while (start < end) {
          final slice = word.substring(start, end);
          final candidate = start == 0 ? slice : '$continuingSubwordPrefix$slice';
          final id = _vocab[candidate];
          if (id != null) {
            matchedId = id;
            break;
          }
          end -= 1;
        }

        if (matchedId == null) {
          matchedAll = false;
          break;
        }

        wordIds.add(matchedId);
        start = end;
      }

      if (matchedAll) {
        ids.addAll(wordIds);
      } else {
        ids.add(unkTokenId);
      }
    }

    return ids;
  }

  /// Exact Viterbi DP segmentation for SentencePiece Unigram models (Multilingual E5 / XLM-RoBERTa).
  List<int> _tokenizeUnigram(String text) {
    final prepared = useMetaspace ? '$metaspaceReplacement${text.replaceAll(' ', metaspaceReplacement)}' : text;
    if (prepared.isEmpty) return const [];

    final n = prepared.length;
    const negInf = -1e30;
    const unkPenalty = -20.0;

    final bestScore = Float64List(n + 1);
    final prevPos = Int32List(n + 1);
    final bestTokenId = Int32List(n + 1);

    for (var i = 1; i <= n; i++) {
      bestScore[i] = negInf;
      prevPos[i] = -1;
      bestTokenId[i] = unkTokenId;
    }

    for (var start = 0; start < n; start++) {
      final baseScore = bestScore[start];
      if (baseScore <= negInf * 0.5) continue;

      final maxEnd = math.min(n, start + _maxPieceLength);
      var foundMatch = false;

      for (var end = start + 1; end <= maxEnd; end++) {
        final piece = prepared.substring(start, end);
        final tokenId = _vocab[piece];
        if (tokenId != null) {
          foundMatch = true;
          final pieceScore = _unigramScores[piece] ?? -10.0;
          final candidateScore = baseScore + pieceScore;
          if (candidateScore > bestScore[end]) {
            bestScore[end] = candidateScore;
            prevPos[end] = start;
            bestTokenId[end] = tokenId;
          }
        }
      }

      // Single-character fallback as <unk> when a character has no piece entry.
      if (!foundMatch) {
        final nextEnd = _nextCodePointEnd(prepared, start);
        final candidateScore = baseScore + unkPenalty;
        if (candidateScore > bestScore[nextEnd]) {
          bestScore[nextEnd] = candidateScore;
          prevPos[nextEnd] = start;
          bestTokenId[nextEnd] = unkTokenId;
        }
      }
    }

    // Backtrack optimal token path and collapse adjacent <unk> characters.
    final reversed = <int>[];
    var cursor = n;
    while (cursor > 0) {
      final prev = prevPos[cursor];
      if (prev < 0) {
        reversed.add(unkTokenId);
        cursor -= 1;
        continue;
      }
      final id = bestTokenId[cursor];
      if (id != unkTokenId || reversed.isEmpty || reversed.last != unkTokenId) {
        reversed.add(id);
      }
      cursor = prev;
    }

    return reversed.reversed.toList();
  }

  List<int> _tokenizeBpe(String text) {
    final words = text.split(' ').where((w) => w.isNotEmpty).toList();
    final ids = <int>[];

    for (var wIdx = 0; wIdx < words.length; wIdx++) {
      final rawWord = words[wIdx];
      final prefixed = useMetaspace
          ? '$metaspaceReplacement$rawWord'
          : (wIdx > 0 && _vocab.containsKey('\u0120$rawWord') ? '\u0120$rawWord' : rawWord);

      final directId = _vocab[prefixed];
      if (directId != null) {
        ids.add(directId);
        continue;
      }

      var symbols = <String>[for (final rune in prefixed.runes) String.fromCharCode(rune)];

      while (symbols.length >= 2) {
        var bestRank = 1 << 30;
        var bestIndex = -1;

        for (var i = 0; i < symbols.length - 1; i++) {
          final rank = _bpeMergeRanks['${symbols[i]} ${symbols[i + 1]}'];
          if (rank != null && rank < bestRank) {
            bestRank = rank;
            bestIndex = i;
          }
        }

        if (bestIndex == -1) break;
        final merged = '${symbols[bestIndex]}${symbols[bestIndex + 1]}';
        symbols = [...symbols.sublist(0, bestIndex), merged, ...symbols.sublist(bestIndex + 2)];
      }

      for (final sym in symbols) {
        ids.add(_vocab[sym] ?? unkTokenId);
      }
    }

    return ids;
  }

  static List<String> _bertPreTokenize(String text) {
    final tokens = <String>[];
    final current = StringBuffer();

    void flush() {
      if (current.isNotEmpty) {
        tokens.add(current.toString());
        current.clear();
      }
    }

    for (final rune in text.runes) {
      if (_isWhitespace(rune)) {
        flush();
      } else if (_isCjkChar(rune) || _isPunctuation(rune)) {
        flush();
        tokens.add(String.fromCharCode(rune));
      } else {
        current.writeCharCode(rune);
      }
    }
    flush();
    return tokens;
  }

  static int _nextCodePointEnd(String text, int start) {
    final unit = text.codeUnitAt(start);
    if (unit >= 0xD800 && unit <= 0xDBFF && start + 1 < text.length) {
      return start + 2;
    }
    return start + 1;
  }

  static int _resolveTokenId(Map<String, int> vocab, List<String> candidates, {required int fallback}) {
    for (final token in candidates) {
      final id = vocab[token];
      if (id != null) return id;
    }
    return fallback;
  }

  static bool _containsNormalizerFlag(Object? node, String key) {
    if (node is Map) {
      if (node[key] == true) return true;
      if (key == 'lowercase' && '${node['type']}'.toLowerCase() == 'lowercase') return true;
      if (key == 'strip_accents' && '${node['type']}'.toLowerCase() == 'stripaccents') return true;
      final nested = node['normalizers'];
      if (nested is List) {
        for (final item in nested) {
          if (_containsNormalizerFlag(item, key)) return true;
        }
      }
    }
    return false;
  }

  static bool _hasPreTokenizerType(Object? node, String typeName) {
    if (node is Map) {
      if (node['type'] == typeName) return true;
      final nested = node['pretokenizers'];
      if (nested is List) {
        for (final item in nested) {
          if (_hasPreTokenizerType(item, typeName)) return true;
        }
      }
    }
    return false;
  }

  static String? _extractMetaspaceReplacement(Object? node) {
    if (node is Map) {
      if (node['type'] == 'Metaspace' && node['replacement'] is String) {
        return node['replacement'] as String;
      }
      final nested = node['pretokenizers'];
      if (nested is List) {
        for (final item in nested) {
          final found = _extractMetaspaceReplacement(item);
          if (found != null) return found;
        }
      }
    }
    return null;
  }

  static bool _isRobertaPostProcessor(Object? postProcessor) {
    if (postProcessor is! Map) return false;
    final type = '${postProcessor['type']}'.toLowerCase();
    if (type.contains('roberta')) return true;
    final pair = postProcessor['pair'];
    if (pair is List) {
      var sepCount = 0;
      for (final item in pair) {
        if (item is Map && item.containsKey('SpecialToken')) {
          final st = item['SpecialToken'];
          if (st is Map && (st['id'] == '</s>' || st['id'] == '[SEP]')) {
            sepCount += 1;
          }
        }
      }
      if (sepCount >= 3) return true;
    }
    return false;
  }

  static bool _isWhitespace(int rune) {
    return rune == 0x20 || rune == 0x09 || rune == 0x0A || rune == 0x0D || rune == 0xA0 || rune == 0x200B || rune == 0x3000;
  }

  static bool _isControlChar(int rune) {
    if (rune == 0x09 || rune == 0x0A || rune == 0x0D) return false;
    return (rune >= 0x00 && rune <= 0x1F) || (rune >= 0x7F && rune <= 0x9F);
  }

  static bool _isCombiningDiacritic(int rune) {
    return (rune >= 0x0300 && rune <= 0x036F) ||
        (rune >= 0x064B && rune <= 0x065F) || // Arabic/Persian harakat diacritics
        rune == 0x0670;
  }

  static bool _isPunctuation(int rune) {
    return (rune >= 33 && rune <= 47) ||
        (rune >= 58 && rune <= 64) ||
        (rune >= 91 && rune <= 96) ||
        (rune >= 123 && rune <= 126) ||
        rune == 0x060C || // Arabic comma ،
        rune == 0x061B || // Arabic semicolon ؛
        rune == 0x061F || // Arabic question mark ؟
        rune == 0x3001 ||
        rune == 0x3002;
  }

  static bool _isCjkChar(int rune) {
    return (rune >= 0x4E00 && rune <= 0x9FFF) || (rune >= 0x3400 && rune <= 0x4DBF) || (rune >= 0xF900 && rune <= 0xFAFF);
  }
}
