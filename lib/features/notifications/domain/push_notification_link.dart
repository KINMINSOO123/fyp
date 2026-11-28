String? pushNotificationId(Map<String, dynamic> data, String signedInUserId) {
  if (data['recipientUserId'] != signedInUserId) return null;
  final id = data['notificationId'];
  return id is String &&
          RegExp(
            r'^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$',
            caseSensitive: false,
          ).hasMatch(id)
      ? id
      : null;
}
