import '../../core/network/api_client.dart';
import '../../core/network/api_endpoints.dart';
import '../../core/network/api_exception.dart';
import 'login_model.dart';


class LoginRepository {

  final ApiClient _api = ApiClient.instance;

  dynamic _data(dynamic response) {
    if (response is! Map || response['APIStatus'] == null) {
      throw const FormatException('Invalid API response');
    }
    if (response['APIStatus'].toString() != '0') {
      throw ApiException(message: response['Message']?.toString() ?? 'Request failed', type: ApiErrorType.validation);
    }
    return response['Data'];
  }

  Future<List<String>> fetchUsernames() async {
    final data = _data(await _api.get(ApiEndpoints.getUser, requiresAuth: false));
    if (data is! List) throw const FormatException('Invalid user list');
    return data.map((row) {
      if (row is! Map || row['Username'] is! String || (row['Username'] as String).trim().isEmpty) throw const FormatException('Invalid username');
      return row['Username'] as String;
    }).toSet().toList();
  }

  Future<List<LoginLocation>> fetchLocations(String username) async {
    final data = _data(await _api.post(ApiEndpoints.getLocation, body: {
      'username': username, 'date': DateTime.now().toUtc().toIso8601String(),
    }, requiresAuth: false));
    if (data is! List) throw const FormatException('Invalid location list');
    final result = <int, LoginLocation>{};
    for (final row in data) {
      if (row is! Map) throw const FormatException('Invalid location');
      final id = int.tryParse(row['LocationId'].toString());
      final name = row['LocationName'];
      if (id == null || id <= 0 || name is! String || name.trim().isEmpty) throw const FormatException('Invalid location');
      result[id] = LoginLocation(id, name.trim());
    }
    return result.values.toList();
  }

  Future<LoginResult> submitLogin(String username, String password, int locationId) async {
    if (username.trim().isEmpty || password.isEmpty || locationId <= 0) {
      throw ApiException(message: 'Username, password and location are required.', type: ApiErrorType.validation);
    }
    final response = await _api.post(ApiEndpoints.submitLogin, body: {'username': username, 'password': password, 'locationId': locationId}, requiresAuth: false);
    final data = _data(response);
    if (data is! Map) throw const FormatException('Invalid login data');
    final id = int.tryParse(data['LoginId'].toString());
    final loc = int.tryParse(data['LocationId'].toString());
    final name = data['Username'];
    final employeeId = int.tryParse(data['EmployeeId'].toString());
    final locationName = data['LocationName'];

    if (id == null || id <= 0 ||
        loc == null || loc <= 0 ||
        name is! String || name.trim().isEmpty) {
      throw const FormatException('Invalid login response');
    }

    if (employeeId == null || employeeId <= 0 ||
        locationName is! String || locationName.trim().isEmpty) {
      throw const FormatException(
        'Login response is missing valid EmployeeId or LocationName.',
      );
    }

    return LoginResult(
      id,
      loc,
      name.trim(),
      employeeId: employeeId,
      locationName: locationName.trim(),
    );
  }
}
