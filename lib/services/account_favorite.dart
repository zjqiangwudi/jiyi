class AccountFavorite {
  const AccountFavorite({
    required this.routeId,
    required this.title,
    this.author = '',
    this.kind = 'local',
    this.available = true,
    this.reason = '',
  });
  final String routeId, title, author, kind, reason;
  final bool available;
  factory AccountFavorite.fromJson(Map<String, dynamic> json) =>
      AccountFavorite(
        routeId: json['routeId'] as String,
        title: json['title'] as String? ?? '收藏的路线',
        author: json['author'] as String? ?? '',
        kind: json['kind'] as String? ?? 'local',
        available: json['available'] != false,
        reason: json['reason'] as String? ?? '',
      );
  Map<String, dynamic> toJson() => {
    'routeId': routeId,
    'title': title,
    'author': author,
    'kind': kind,
    'available': available,
    'reason': reason,
  };
}

class FavoriteChange {
  const FavoriteChange(this.saved);
  final bool saved;
  String get message => saved ? '收藏成功，正在同步到账号' : '已取消收藏，正在同步到账号';
}
