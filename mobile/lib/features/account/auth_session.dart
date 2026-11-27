class AuthSession {
  const AuthSession({
    required this.token,
    required this.userId,
    required this.email,
    required this.name,
    this.emailVerified = false,
    this.createdAt,
    this.emailSent = false,
  });

  final String token;
  final int userId;
  final String email;
  final String name;
  final bool emailVerified;
  final DateTime? createdAt;
  final bool emailSent;

  factory AuthSession.fromJson(Map<String, dynamic> json) {
    final created = json['created_at'];
    return AuthSession(
      token: json['token'] as String? ?? '',
      userId: (json['user_id'] as num).toInt(),
      email: json['email'] as String? ?? '',
      name: json['name'] as String? ?? '',
      emailVerified: json['email_verified'] == true,
      createdAt: created is String ? DateTime.tryParse(created)?.toUtc() : null,
      emailSent: json['email_sent'] == true,
    );
  }

  AuthSession copyWith({
    String? token,
    bool? emailVerified,
    DateTime? createdAt,
    bool? emailSent,
  }) {
    return AuthSession(
      token: token ?? this.token,
      userId: userId,
      email: email,
      name: name,
      emailVerified: emailVerified ?? this.emailVerified,
      createdAt: createdAt ?? this.createdAt,
      emailSent: emailSent ?? this.emailSent,
    );
  }
}
