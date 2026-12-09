import 'package:equatable/equatable.dart';

enum UserRole {
  admin('Admin / Manager', '/admin'),
  waiter('Waiter', '/waiter'),
  kitchen('Kitchen', '/kitchen');

  const UserRole(this.label, this.homePath);

  final String label;
  final String homePath;

  static UserRole parse(String value) =>
      UserRole.values.firstWhere((r) => r.name == value,
          orElse: () => throw FormatException('Unknown role: $value'));
}

class User extends Equatable {
  const User({
    required this.id,
    required this.fullName,
    required this.email,
    required this.role,
    this.phone,
    this.isActive = true,
  });

  final int id;
  final String fullName;
  final String email;
  final UserRole role;
  final String? phone;
  final bool isActive;

  factory User.fromJson(Map<String, dynamic> json) => User(
        id: json['id'] as int,
        fullName: json['full_name'] as String,
        email: json['email'] as String,
        role: UserRole.parse(json['role'] as String),
        phone: json['phone'] as String?,
        isActive: json['is_active'] as bool? ?? true,
      );

  @override
  List<Object?> get props => [id, fullName, email, role, phone, isActive];
}
