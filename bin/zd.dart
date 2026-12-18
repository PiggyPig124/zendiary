import 'dart:io';

import 'package:zendiary/cli/zd_cli.dart';

Future<void> main(List<String> args) async {
  exitCode = await runZdCli(args);
}
