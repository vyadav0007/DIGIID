class UserModel {
  final String? sub;
  final String? email;
  final String? name;
  final String? digiId;
  final String? bloodGroup;
  final String? dateOfBirth;
  final String? phone;
  final bool? isCardLinked;

  UserModel({
    this.sub,
    this.email,
    this.name,
    this.digiId,
    this.bloodGroup,
    this.dateOfBirth,
    this.phone,
    this.isCardLinked,
  });

  factory UserModel.fromJson(Map<String, dynamic> json) {
    return UserModel(
      sub: json['sub']?.toString(),
      email: json['email']?.toString(),
      name: json['name']?.toString(),
      digiId: json['digiId']?.toString(),
      bloodGroup: json['bloodGroup']?.toString(),
      dateOfBirth: json['dateOfBirth']?.toString(),
      phone: json['phone']?.toString(),
      isCardLinked: json['isCardLinked'] as bool?,
    );
  }

  Map<String, dynamic> toJson() => {
    if (sub != null) 'sub': sub,
    if (email != null) 'email': email,
    if (name != null) 'name': name,
    if (digiId != null) 'digiId': digiId,
    if (bloodGroup != null) 'bloodGroup': bloodGroup,
    if (dateOfBirth != null) 'dateOfBirth': dateOfBirth,
    if (phone != null) 'phone': phone,
    if (isCardLinked != null) 'isCardLinked': isCardLinked,
  };
}

class RfidCardModel {
  final String cardId;
  final String cardReference;
  final String? cardUid;
  final String status;
  final String linkedAt;
  final String? registeredAt;
  final String physicalVerificationStatus;
  final String? label;

  RfidCardModel({
    required this.cardId,
    required this.cardReference,
    this.cardUid,
    required this.status,
    required this.linkedAt,
    this.registeredAt,
    this.physicalVerificationStatus = 'UNKNOWN',
    this.label,
  });

  factory RfidCardModel.fromJson(Map<String, dynamic> json) => RfidCardModel(
    cardId: json['cardId'] ?? '',
    cardReference: json['cardReference'] ?? '',
    cardUid: json['cardUid']?.toString(),
    status: json['status']?.toString() ?? 'UNREGISTERED',
    linkedAt: json['linkedAt']?.toString() ?? '',
    registeredAt: json['registeredAt']?.toString(),
    physicalVerificationStatus:
        json['physicalVerificationStatus']?.toString() ?? 'UNKNOWN',
    label: json['label']?.toString(),
  );

  Map<String, dynamic> toJson() => {
    'cardId': cardId,
    'cardReference': cardReference,
    if (cardUid != null) 'cardUid': cardUid,
    'status': status,
    'linkedAt': linkedAt,
    if (registeredAt != null) 'registeredAt': registeredAt,
    'physicalVerificationStatus': physicalVerificationStatus,
    if (label != null) 'label': label,
  };
}

enum DocumentCategory { personal, educational, medical, identity, other }

class DocumentItem {
  final String id;
  final String title;
  final DocumentCategory category;
  final String fileName;
  final String uploadedAt;
  final int fileSizeBytes;
  final String mimeType;
  final String privacy;
  final String? downloadUrl;

  DocumentItem({
    required this.id,
    required this.title,
    required this.category,
    required this.fileName,
    required this.uploadedAt,
    required this.fileSizeBytes,
    this.mimeType = 'application/octet-stream',
    this.privacy = 'PRIVATE',
    this.downloadUrl,
  });

  factory DocumentItem.fromJson(Map<String, dynamic> json) {
    DocumentCategory cat = DocumentCategory.other;
    final catStr = json['category']?.toString().toLowerCase();
    if (catStr == 'medical') cat = DocumentCategory.medical;
    if (catStr == 'educational') cat = DocumentCategory.educational;
    if (catStr == 'identity') cat = DocumentCategory.identity;
    if (catStr == 'personal') cat = DocumentCategory.personal;

    return DocumentItem(
      id: json['id'] ?? '',
      title: json['title'] ?? '',
      category: cat,
      fileName: json['fileName'] ?? '',
      uploadedAt: json['uploadedAt']?.toString() ?? '',
      fileSizeBytes: json['fileSizeBytes'] is num
          ? (json['fileSizeBytes'] as num).toInt()
          : 0,
      mimeType: json['mimeType']?.toString() ?? 'application/octet-stream',
      privacy: json['privacy']?.toString() ?? 'PRIVATE',
      downloadUrl: json['downloadUrl']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'category': category.name,
    'fileName': fileName,
    'uploadedAt': uploadedAt,
    'fileSizeBytes': fileSizeBytes,
    'mimeType': mimeType,
    'privacy': privacy,
    if (downloadUrl != null) 'downloadUrl': downloadUrl,
  };
}

class AccessRequestModel {
  final String requestId;
  final String organizationName;
  final String organizationLogo;
  final String purpose;
  final List<String> requestedFields;
  final Map<String, bool> approvedFields;
  final List<String> requestedDocuments;
  final List<String> approvedDocuments;
  final String status; // PENDING, APPROVED, REJECTED
  final String requestedAt;
  final String expiresAt;

  AccessRequestModel({
    required this.requestId,
    required this.organizationName,
    required this.purpose,
    required this.requestedFields,
    required this.approvedFields,
    required this.status,
    required this.requestedAt,
    this.requestedDocuments = const [],
    this.approvedDocuments = const [],
    this.expiresAt = '',
    this.organizationLogo = '',
  });

  factory AccessRequestModel.fromJson(Map<String, dynamic> json) {
    final fields = List<String>.from(json['requestedFields'] ?? []);
    final approved = Map<String, bool>.from(json['approvedFields'] ?? {});
    return AccessRequestModel(
      requestId: json['requestId'] ?? '',
      organizationName: json['requesterName'] ?? json['organizationName'] ?? '',
      purpose: json['purpose'] ?? '',
      requestedFields: fields,
      approvedFields: approved,
      status: json['status']?.toString() ?? 'UNKNOWN',
      requestedAt: json['requestedAt']?.toString() ?? '',
      requestedDocuments: List<String>.from(json['requestedDocuments'] ?? []),
      approvedDocuments: List<String>.from(json['approvedDocuments'] ?? []),
      expiresAt: json['expiresAt']?.toString() ?? '',
      organizationLogo: json['organizationLogo'] ?? '',
    );
  }
}
