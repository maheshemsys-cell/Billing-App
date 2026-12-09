
// Screen owns focus and presentation; controller coordinates authentication.
import '../../core/services/auth_service.dart';

class LoginController {
  Future<List<String>> fetchUsernames({bool offline = false}) => AuthService.fetchUsernames(offline: offline);
  Future<List<({int id, String name, String location})>> fetchLocations(String username, {bool offline = false}) => AuthService.fetchLocations(username, offline: offline);
  Future<bool> login(String username, String password, {required int locationId, bool offline = false}) => AuthService.login(username, password, locationId: locationId, offline: offline);
  String? get error => AuthService.lastError;
  Future<String?> getUserName() => AuthService.getUserName();
}
