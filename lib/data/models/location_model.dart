class StoreLocation {
  final String id;
  final String name;
  final String type;
  final String address;

  const StoreLocation({
    required this.id,
    required this.name,
    required this.type,
    this.address = '',
  });

  factory StoreLocation.fromMap(Map<String, dynamic> map) {
    return StoreLocation(
      id: map['id'] as String,
      name: map['name'] as String,
      type: map['type'] as String? ?? 'store',
      address: map['address'] as String? ?? '',
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'type': type,
      'address': address,
    };
  }
}
