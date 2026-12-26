/// Counts only, with no personal metadata, prompt text or platform credentials.
/// A missing report denotes an older cached mix, never a feed failure.
final class DailySources {
  const DailySources({
    required this.feeds,
    required this.failed,
    required this.received,
    required this.eligible,
    required this.sent,
    required this.total,
    this.searched = 0,
    this.verified = 0,
    this.unanswered = 0,
  });

  final int feeds, failed, received, eligible, sent, total;
  final int searched, verified, unanswered;

  Map<String, int> toJson() => {
    'feeds': feeds,
    'failed': failed,
    'received': received,
    'eligible': eligible,
    'sent': sent,
    'total': total,
    'searched': searched,
    'verified': verified,
    'unanswered': unanswered,
  };

  static DailySources? read(Object? value) {
    if (value
        case {
          'feeds': int feeds,
          'failed': int failed,
          'received': int received,
          'eligible': int eligible,
          'sent': int sent,
          'total': int total,
        }
        when failed >= 0 &&
            feeds >= failed &&
            received >= 0 &&
            sent >= 0 &&
            eligible >= sent &&
            total >= sent &&
            total <= 64) {
      final searched = value['searched'] ?? 0;
      final verified = value['verified'] ?? 0;
      final unanswered = value['unanswered'] ?? 0;
      if (searched is! int ||
          searched < 0 ||
          searched > 12 ||
          verified is! int ||
          verified < 0 ||
          verified > searched ||
          unanswered is! int ||
          unanswered < 0 ||
          unanswered + verified > searched) {
        return null;
      }
      return DailySources(
        feeds: feeds,
        failed: failed,
        received: received,
        eligible: eligible,
        sent: sent,
        total: total,
        searched: searched,
        verified: verified,
        unanswered: unanswered,
      );
    }
    return null;
  }
}

/// Keep the leading picks and their relative order. If one source crowds
/// out new platform tracks, use at most the last third of the shortlist to
/// restore them. Never draw below the user's “less often” boundary, undo a
/// filter or introduce an item outside the pool the caller has authorized.
List<T> dailyVariety<T>(
  List<T> ranked,
  int limit, {
  required bool Function(T) platform,
  required bool Function(T) promotable,
}) {
  if (ranked.length <= limit) return ranked;
  final head = ranked.take(limit).toList();
  bool discovery(T item) => platform(item) && promotable(item);
  final shortage = limit ~/ 3 - head.where(discovery).length;
  if (shortage <= 0) return head;
  final extra = ranked.skip(limit).where(discovery).take(shortage).toList();
  if (extra.isEmpty) return head;
  var remove = extra.length;
  for (var i = head.length - 1; i >= 0 && remove > 0; i--) {
    if (!discovery(head[i])) {
      head.removeAt(i);
      remove--;
    }
  }
  return head..addAll(extra);
}

/// Additional verified suggestions arrive after the ranked IDs. Keep the
/// first two picks and relative order in each source, but don't bury the
/// entire online selection below the first screen. Do this once, when saving.
List<T> spreadDailyDiscoveries<T>(
  List<T> selected, {
  required bool Function(T) platform,
  required bool Function(T) promotable,
}) {
  final mix = selected.toList();
  var streamed = 0;
  for (var i = 0; i < mix.length; i++) {
    if (platform(mix[i])) {
      streamed++;
    } else if ((i + 1) ~/ 3 > streamed) {
      final next = mix.indexWhere(platform, i + 1);
      if (next < 0 || !promotable(mix[next])) break;
      mix.insert(i, mix.removeAt(next));
      streamed++;
    }
  }
  return mix;
}
