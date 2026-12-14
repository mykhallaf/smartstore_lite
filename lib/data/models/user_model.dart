enum UserRole {
  manager,
  staff;

  static UserRole fromName(String? value) {
    return value == 'manager' ? UserRole.manager : UserRole.staff;
  }

  String get label => this == UserRole.manager ? 'Manager' : 'Staff';
}

class AppUser {
  final String uid;
  final String email;
  final String name;
  final UserRole role;
  final int? lastLoginAt;
  final String? defaultLocationId;

  const AppUser({
    required this.uid,
    required this.email,
    required this.name,
    required this.role,
    this.lastLoginAt,
    this.defaultLocationId,
  });

  bool get isManager => role == UserRole.manager;

  factory AppUser.fromMap(Map<String, dynamic> map) {
    return AppUser(
      uid: map['uid'] as String,
      email: map['email'] as String,
      name: map['name'] as String,
      role: UserRole.fromName(map['role'] as String?),
      lastLoginAt: map['last_login_at'] as int?,
      defaultLocationId: map['default_location_id'] as String?,
    );
  }

  factory AppUser.fromFirestore(String uid, Map<String, dynamic> data) {
    return AppUser(
      uid: uid,
      email: data['email'] as String? ?? '',
      name: data['name'] as String? ?? '',
      role: UserRole.fromName(data['role'] as String?),
      defaultLocationId: data['defaultLocationId'] as String?,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'uid': uid,
      'email': email,
      'name': name,
      'role': role.name,
      'last_login_at': lastLoginAt,
      'default_location_id': defaultLocationId,
    };
  }

  Map<String, dynamic> toFirestoreMap() {
    return {
      'uid': uid,
      'name': name,
      'email': email,
      'role': role.name,
      'defaultLocationId': defaultLocationId,
    };
  }

  AppUser copyWith({
    String? email,
    String? name,
    UserRole? role,
    int? lastLoginAt,
    String? defaultLocationId,
    bool clearDefaultLocationId = false,
  }) {
    return AppUser(
      uid: uid,
      email: email ?? this.email,
      name: name ?? this.name,
      role: role ?? this.role,
      lastLoginAt: lastLoginAt ?? this.lastLoginAt,
      defaultLocationId: clearDefaultLocationId
          ? null
          : defaultLocationId ?? this.defaultLocationId,
    );
  }
}
