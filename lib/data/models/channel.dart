import 'json_utils.dart';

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
        name: asText(json['name']) ?? 'Canale',
        categoryId: (json['category_id'] ?? '').toString(),
        logoUrl: asText(json['stream_icon']),
        epgChannelId: asText(json['epg_channel_id']),
      );
}
