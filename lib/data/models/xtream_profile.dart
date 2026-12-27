enum PlaylistKind { xtream, m3u }

class XtreamProfile {
  const XtreamProfile({
    required this.id,
    required this.name,
    required this.host,
    required this.username,
    this.kind = PlaylistKind.xtream,
    this.m3uUrl,
    this.epgUrl,
    this.scope,
    this.syncKey,
    this.updatedAt = 0,
  });

  final String id;
  final String name;

  /// Xtream server base URL (kind == xtream). Empty for M3U playlists.
  final String host;
  final String username;

  /// How this playlist is served.
  final PlaylistKind kind;

  /// M3U playlist URL (kind == m3u).
  final String? m3uUrl;

  /// Optional XMLTV EPG URL (kind == m3u).
  final String? epgUrl;

  /// Sotto quale nome si salvano preferiti e progressi (vedi PlaylistScope).
  final String? scope;

  /// Il nome della playlist nella sincronizzazione, uguale su ogni dispositivo
  /// ([id] invece è locale). Si assegna una volta e resta anche modificandola.
  final String? syncKey;

  /// Quando è stata aggiunta o modificata; zero prima della 1.19.
  final int updatedAt;

  bool get isM3u => kind == PlaylistKind.m3u;

  XtreamProfile copyWith({
    String? name,
    String? host,
    String? username,
    PlaylistKind? kind,
    String? m3uUrl,
    String? epgUrl,
    String? scope,
    String? syncKey,
    int? updatedAt,
  }) {
    return XtreamProfile(
      id: id,
      name: name ?? this.name,
      host: host ?? this.host,
      username: username ?? this.username,
      kind: kind ?? this.kind,
      m3uUrl: m3uUrl ?? this.m3uUrl,
      epgUrl: epgUrl ?? this.epgUrl,
      scope: scope ?? this.scope,
      syncKey: syncKey ?? this.syncKey,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'host': host,
        'username': username,
        'kind': kind.name,
        'm3uUrl': m3uUrl,
        'epgUrl': epgUrl,
        'scope': scope,
        'syncKey': syncKey,
        'updatedAt': updatedAt,
      };

  factory XtreamProfile.fromMap(Map<dynamic, dynamic> map) => XtreamProfile(
        id: map['id'] as String,
        name: map['name'] as String,
        host: (map['host'] as String?) ?? '',
        username: (map['username'] as String?) ?? '',
        kind: PlaylistKind.values.firstWhere(
          (k) => k.name == map['kind'],
          orElse: () => PlaylistKind.xtream,
        ),
        m3uUrl: map['m3uUrl'] as String?,
        epgUrl: map['epgUrl'] as String?,
        scope: map['scope'] as String?,
        syncKey: map['syncKey'] as String?,
        updatedAt: (map['updatedAt'] as num?)?.toInt() ?? 0,
      );
}
