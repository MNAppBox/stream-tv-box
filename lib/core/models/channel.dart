class Channel {
  const Channel({
    required this.id,
    required this.name,
    required this.url,
    this.group = 'General',
    this.logoUrl,
  });

  final String id;
  final String name;
  final String url;
  final String group;
  final String? logoUrl;

  factory Channel.fromJson(Map<String, dynamic> json) {
    return Channel(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? 'Unknown Channel',
      url: json['url'] as String? ?? '',
      group: json['group'] as String? ?? 'General',
      logoUrl: json['logoUrl'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'url': url,
      'group': group,
      'logoUrl': logoUrl,
    };
  }
}
