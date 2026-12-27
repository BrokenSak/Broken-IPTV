class Channel {
  const Channel({
    required this.streamId,
    required this.name,
    required this.categoryId,
    this.logoUrl,
    this.epgChannelId,
  });

  final String streamId;
  final String name;
  final String categoryId;
  final String? logoUrl;
  final String? epgChannelId;

  factory Channel.fromJson(Map<String, dynamic> json) => Channel(
        streamId: json['stream_id'].toString(),
        name: (json['name'] as String?)?.trim() ?? 'Canale',
        categoryId: (json['category_id'] ?? '').toString(),
        logoUrl: (json['stream_icon'] as String?)?.trim().isNotEmpty == true
            ? json['stream_icon'] as String
            : null,
        epgChannelId: (json['epg_channel_id'] as String?)?.trim().isNotEmpty == true
            ? json['epg_channel_id'] as String
            : null,
      );
}
