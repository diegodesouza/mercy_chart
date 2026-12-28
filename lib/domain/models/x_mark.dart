import 'package:material_ui/material_ui.dart';

/// Records a single X mark placed on a child's Mercy Chart with an optional
/// short note describing the context and the prize that was at stake.
@immutable
class XMark {
  XMark({
    required this.timestamp,
    String? note,
    required this.childId,
    this.prizeId,
    this.prizeName,
    this.prizeEmoji,
    this.prizeAwarded,
  }) : note = normalizeNote(note);

  /// Maximum character length allowed for an X mark note.
  static const int maxNoteLength = 200;

  final DateTime timestamp;
  final String? note;
  final String childId;
  final String? prizeId;
  final String? prizeName;
  final String? prizeEmoji;

  /// Whether the prize at stake in this mark's cycle was awarded.
  ///
  /// `null` indicates legacy data recorded before award tracking existed.
  final bool? prizeAwarded;

  /// Trims whitespace, converts empty text to `null`, and enforces
  /// [maxNoteLength].
  static String? normalizeNote(String? raw) {
    if (raw == null) {
      return null;
    }
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    if (trimmed.length > maxNoteLength) {
      return trimmed.substring(0, maxNoteLength);
    }
    return trimmed;
  }

  XMark copyWith({
    DateTime? timestamp,
    Object? note = _sentinel,
    String? childId,
    Object? prizeId = _sentinel,
    Object? prizeName = _sentinel,
    Object? prizeEmoji = _sentinel,
    Object? prizeAwarded = _sentinel,
  }) {
    return XMark(
      timestamp: timestamp ?? this.timestamp,
      note: identical(note, _sentinel) ? this.note : note as String?,
      childId: childId ?? this.childId,
      prizeId: identical(prizeId, _sentinel)
          ? this.prizeId
          : prizeId as String?,
      prizeName: identical(prizeName, _sentinel)
          ? this.prizeName
          : prizeName as String?,
      prizeEmoji: identical(prizeEmoji, _sentinel)
          ? this.prizeEmoji
          : prizeEmoji as String?,
      prizeAwarded: identical(prizeAwarded, _sentinel)
          ? this.prizeAwarded
          : prizeAwarded as bool?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'timestamp': timestamp.toIso8601String(),
      if (note != null) 'note': note,
      'childId': childId,
      if (prizeId != null) 'prizeId': prizeId,
      if (prizeName != null) 'prizeName': prizeName,
      if (prizeEmoji != null) 'prizeEmoji': prizeEmoji,
      if (prizeAwarded != null) 'prizeAwarded': prizeAwarded,
    };
  }

  factory XMark.fromJson(Map<String, dynamic> json) {
    final timestampRaw = json['timestamp'] as String?;
    return XMark(
      timestamp: timestampRaw != null
          ? DateTime.tryParse(timestampRaw) ?? DateTime.now()
          : DateTime.now(),
      note: json['note'] as String?,
      childId: json['childId'] as String? ?? '',
      prizeId: json['prizeId'] as String?,
      prizeName: json['prizeName'] as String?,
      prizeEmoji: json['prizeEmoji'] as String?,
      prizeAwarded: json['prizeAwarded'] as bool?,
    );
  }

  static const Object _sentinel = Object();

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is XMark &&
            other.timestamp == timestamp &&
            other.note == note &&
            other.childId == childId &&
            other.prizeId == prizeId &&
            other.prizeName == prizeName &&
            other.prizeEmoji == prizeEmoji &&
            other.prizeAwarded == prizeAwarded;
  }

  @override
  int get hashCode => Object.hash(
    timestamp,
    note,
    childId,
    prizeId,
    prizeName,
    prizeEmoji,
    prizeAwarded,
  );
}
