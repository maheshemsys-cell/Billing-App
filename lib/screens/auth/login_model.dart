class LoginLocation {
  final int id;
  final String name;
  const LoginLocation(this.id, this.name);
}

class LoginResult {
  final int loginId, locationId, employeeId;
  final String username, locationName;

  const LoginResult(
      this.loginId,
      this.locationId,
      this.username, {
        required this.employeeId,
        required this.locationName,
      });
}
