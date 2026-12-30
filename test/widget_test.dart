import 'package:flutter_test/flutter_test.dart';
import 'package:ps4_drop/ftp.dart';

void main() {
  test('large files and spaces', () {
    expect(
      parseList(
        '-rw 1 0 0 53687091200 Jan 1 2026 My game.pkg\r\n',
      )['My game.pkg'],
      53687091200,
    );
  });
  test('local only', () {
    expect(local('192.168.1.10'), true);
    expect(local('8.8.8.8'), false);
  });
}
