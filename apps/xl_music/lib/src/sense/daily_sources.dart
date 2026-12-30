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

/// A platform's guess can introduce a new artist, but can't displace the
/// listener's own evidence. Keep both orders, opening one slot per five
/// tracks for unconfirmed suggestions. Empty libraries may use the rest.
/// Apply this before the plugin's bounded input and again after it reorders.
List<T> memoryFirst<T>(
  Iterable<T> ranked,
  int limit, {
  required bool Function(T) unconfirmed,
  required bool Function(T) demoted,
  bool Function(T)? matched,
}) {
  if (limit <= 0) return [];
  final selected = <T>[], explore = <T>[], less = <T>[];
  var next = 0;
  for (final row in ranked) {
    if (demoted(row)) {
      less.add(row);
    } else if (unconfirmed(row)) {
      explore.add(row);
    } else {
      selected.add(row);
    }
    if (selected.length >= limit) break;
    if (selected.length % 5 == 4 && next < explore.length) {
      selected.add(explore[next++]);
      if (selected.length >= limit) break;
    }
  }
  selected.addAll(explore.skip(next).take(limit - selected.length));
  selected.addAll(less.take(limit - selected.length));
  // A long local library shouldn't bury every verified catalog match.
  // A service's unknown suggestions never qualify for this second pass.
  if (matched == null || selected.length < limit || limit < 3) return selected;
  bool eligible(T row) => matched(row) && !demoted(row) && !unconfirmed(row);
  final missing = limit ~/ 3 - selected.where(eligible).length;
  if (missing <= 0) return selected;
  final chosen = selected.toSet();
  final extra = ranked.where((r) => !chosen.contains(r) && eligible(r));
  return dailyVariety(
    [...selected, ...extra.take(missing)],
    limit,
    platform: eligible,
    promotable: (_) => true,
  );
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
