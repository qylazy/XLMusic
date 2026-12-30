part of 'music_platform.dart';

/// Compiled platform plugins use the same v2 capabilities and query names as
/// external packages. Only these bindings may dispatch to AccountController.
/// An external ID or a permission string can never select a native session.
enum AccountBinding { musicKit, spotify, qr }

final class AccountPluginManifest {
  const AccountPluginManifest({
    required this.name,
    required this.description,
    required this.binding,
    required this.hosts,
    required this.badge,
    required this.color,
    required this.permissions,
    this.website = false,
    this.webFavorites = false,
  });
  final String name, description, badge, color;
  final AccountBinding binding;
  final List<String> hosts, permissions;
  final bool website, webFavorites;

  static const _catalog = [
    'library.playlists',
    'catalog.fetch',
    'artwork.fetch',
  ];
  static const _search = ['search.tracks', 'search.artists'];
  static const _streaming = [
    ..._catalog,
    ..._search,
    'search.playlists',
    'library.favorites',
    'library.recommendations',
    'library.daily',
    'audio.resolve',
  ];

  static const Map<AccountPlatform, AccountPluginManifest> builtins = {
    AccountPlatform.apple: AccountPluginManifest(
      name: 'Apple Music',
      description: '使用 MusicKit 授权和播放，也可打开 Apple Music 官网',
      binding: AccountBinding.musicKit,
      badge: 'AM',
      color: '#FA4266',
      hosts: [
        'music.apple.com',
        'account.apple.com',
        'appleid.apple.com',
        'idmsa.apple.com',
      ],
      permissions: [..._catalog, ..._search, 'library.recommendations'],
      website: true,
      webFavorites: true,
    ),
    AccountPlatform.spotify: AccountPluginManifest(
      name: 'Spotify',
      description: '只申请读取私密歌单、读取已收藏的曲目以及查看和控制 Spotify Connect 播放所需的权限',
      binding: AccountBinding.spotify,
      badge: 'SP',
      color: '#1ED760',
      hosts: [
        'accounts.spotify.com',
        'api.spotify.com',
        'www.spotify.com',
        'developer.spotify.com',
      ],
      permissions: [
        ..._catalog,
        ..._search,
        'search.playlists',
        'library.favorites',
      ],
    ),
    AccountPlatform.netease: AccountPluginManifest(
      name: '网易云音乐',
      description: '在隔离窗口访问网易云音乐官网',
      binding: AccountBinding.qr,
      badge: 'NE',
      color: '#ED252D',
      hosts: [
        'music.163.com',
        'y.music.163.com',
        'reg.163.com',
        'dl.reg.163.com',
        'passport.163.com',
      ],
      permissions: _streaming,
      website: true,
      webFavorites: true,
    ),
    AccountPlatform.qq: AccountPluginManifest(
      name: 'QQ 音乐',
      description: '在隔离窗口访问 QQ 音乐官网',
      binding: AccountBinding.qr,
      badge: 'QQ',
      color: '#FBDD1B',
      hosts: [
        'y.qq.com',
        'i.y.qq.com',
        'u.y.qq.com',
        'graph.qq.com',
        'ptlogin2.qq.com',
        'ui.ptlogin2.qq.com',
        'xui.ptlogin2.qq.com',
        'ssl.ptlogin2.qq.com',
        'open.weixin.qq.com',
        'login.weixin.qq.com',
      ],
      permissions: _streaming,
      website: true,
      webFavorites: true,
    ),
    AccountPlatform.kugou: AccountPluginManifest(
      name: '酷狗音乐',
      description: '在隔离窗口访问酷狗音乐官网',
      binding: AccountBinding.qr,
      badge: 'KG',
      color: '#2184FF',
      hosts: [
        'www.kugou.com',
        'kugou.com',
        'login.kugou.com',
        'login-user.kugou.com',
        'user.kugou.com',
        'gateway.kugou.com',
        'm.kugou.com',
        'songsearch.kugou.com',
      ],
      permissions: [..._catalog, ..._search, 'audio.resolve', 'library.daily'],
      website: true,
      webFavorites: true,
    ),
    AccountPlatform.soda: AccountPluginManifest(
      name: '汽水音乐',
      description: '用抖音扫码，只读查看喜欢的歌曲、个人歌单与推荐歌单',
      binding: AccountBinding.qr,
      badge: 'QS',
      color: '#A79CFF',
      hosts: ['qishui.douyin.com'],
      permissions: [
        ..._search,
        'audio.resolve',
        ..._catalog,
        'library.favorites',
        'library.recommendations',
      ],
    ),
  };
}
