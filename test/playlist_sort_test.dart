import 'package:flutter_test/flutter_test.dart';
import 'package:personal_hymns_library/domain/entities/playlist.dart';
import 'package:personal_hymns_library/domain/entities/playlist_sort.dart';
import 'package:personal_hymns_library/presentation/providers/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const sunday = Playlist(id: 1, playlistName: 'sunday', songIds: [1, 2]);
  const easter = Playlist(id: 2, playlistName: 'Easter', songIds: [1, 2, 3]);
  const advent = Playlist(id: 3, playlistName: 'advent', songIds: [4]);
  const playlists = [sunday, easter, advent];

  List<String> names(List<Playlist> list) =>
      [for (final playlist in list) playlist.playlistName];

  test('newest first is the default', () {
    expect(PlaylistSort.defaultSort, PlaylistSort.newest);
    expect(PlaylistSort.fromStorage(null), PlaylistSort.newest);
    expect(PlaylistSort.fromStorage('unknown'), PlaylistSort.newest);
  });

  test('newest and oldest follow creation order', () {
    expect(names(PlaylistSort.newest.apply(playlists)),
        ['advent', 'Easter', 'sunday']);
    expect(names(PlaylistSort.oldest.apply(playlists)),
        ['sunday', 'Easter', 'advent']);
  });

  test('name sorts ignore letter case', () {
    expect(names(PlaylistSort.nameAscending.apply(playlists)),
        ['advent', 'Easter', 'sunday']);
    expect(names(PlaylistSort.nameDescending.apply(playlists)),
        ['sunday', 'Easter', 'advent']);
  });

  test('most songs first, ties broken by name', () {
    const tie = Playlist(id: 4, playlistName: 'Baptism', songIds: [5, 6]);
    expect(names(PlaylistSort.mostSongs.apply([...playlists, tie])),
        ['Easter', 'Baptism', 'sunday', 'advent']);
  });

  test('does not change the original list', () {
    final original = [...playlists];
    PlaylistSort.nameAscending.apply(original);
    expect(original, playlists);
  });

  test('settings remember the chosen sort', () async {
    SharedPreferences.setMockInitialValues({});
    final provider = SettingsProvider();
    await provider.load();
    expect(provider.playlistSort, PlaylistSort.newest);

    await provider.setPlaylistSort(PlaylistSort.nameAscending);

    final reloaded = SettingsProvider();
    await reloaded.load();
    expect(reloaded.playlistSort, PlaylistSort.nameAscending);
  });
}
