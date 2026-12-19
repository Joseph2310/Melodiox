import 'playlist.dart';

/// How the playlists page orders its list.
///
/// Playlists don't store a creation date, but their ids come from SQLite
/// AUTOINCREMENT and only ever increase, so ordering by id is the order the
/// playlists were created in.
enum PlaylistSort {
  newest,
  oldest,
  nameAscending,
  nameDescending,
  mostSongs;

  static const defaultSort = PlaylistSort.newest;

  String get storageValue => name;

  String get label {
    return switch (this) {
      PlaylistSort.newest => 'Newest first',
      PlaylistSort.oldest => 'Oldest first',
      PlaylistSort.nameAscending => 'Name (A–Z)',
      PlaylistSort.nameDescending => 'Name (Z–A)',
      PlaylistSort.mostSongs => 'Most songs',
    };
  }

  static PlaylistSort fromStorage(String? value) {
    for (final sort in PlaylistSort.values) {
      if (sort.storageValue == value) {
        return sort;
      }
    }
    return defaultSort;
  }

  /// Returns a new sorted list; [playlists] is left unchanged.
  List<Playlist> apply(List<Playlist> playlists) {
    final sorted = [...playlists];
    sorted.sort((a, b) {
      final comparison = switch (this) {
        PlaylistSort.newest => _compareIds(b, a),
        PlaylistSort.oldest => _compareIds(a, b),
        PlaylistSort.nameAscending => _compareNames(a, b),
        PlaylistSort.nameDescending => _compareNames(b, a),
        PlaylistSort.mostSongs => b.songIds.length.compareTo(a.songIds.length),
      };
      // Keep equal entries in a stable, predictable order.
      return comparison != 0 ? comparison : _compareNames(a, b);
    });
    return sorted;
  }

  static int _compareIds(Playlist a, Playlist b) =>
      (a.id ?? 0).compareTo(b.id ?? 0);

  static int _compareNames(Playlist a, Playlist b) =>
      a.playlistName.toLowerCase().compareTo(b.playlistName.toLowerCase());
}
