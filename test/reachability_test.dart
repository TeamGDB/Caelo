import 'dart:io';
import 'package:caelo/core/reachability.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'desktop rejects denials, redirects, empty or oversized replies',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        final path = request.uri.pathSegments.single;
        final response = request.response;
        if (path == 'redirect') {
          await response.redirect(Uri.parse('/200'));
          return;
        }
        response.statusCode = int.tryParse(path) ?? 200;
        if (path != 'empty') {
          response.write(path == 'oversize' ? 'a' * 4097 : 'content');
        }
        await response.close();
      });
      for (final path in [
        '200',
        'empty',
        'oversize',
        'redirect',
        '403',
        '429',
        '500',
      ]) {
        final check = Reachability(
          url: 'http://127.0.0.1:${server.port}/$path',
        );
        expect(await check.check(), path == '200', reason: path);
      }
    },
  );
}
