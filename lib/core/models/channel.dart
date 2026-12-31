import 'channel_region.dart';

class Channel {
  const Channel({
    required this.id,
    required this.name,
    required this.url,
    this.group = 'General',
    this.logoUrl,
    this.tvgId,
    this.region = ChannelRegion.germany,
  });

  final String id;
  final String name;
  final String url;
  final String group;
  final String? logoUrl;
  final String? tvgId;
  final ChannelRegion region;

  factory Channel.fromJson(Map<String, dynamic> json) {
    return Channel(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? 'Unknown Channel',
      url: json['url'] as String? ?? '',
      group: json['group'] as String? ?? 'General',
      logoUrl: json['logoUrl'] as String?,
      tvgId: json['tvgId'] as String?,
      region: ChannelRegion.fromCode(json['region']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'url': url,
      'group': group,
      'logoUrl': logoUrl,
      'tvgId': tvgId,
      if (!region.germanVpn) 'region': region.code,
    };
  }
}

