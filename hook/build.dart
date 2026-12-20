import 'package:flutter_rust_bridge_hooks/flutter_rust_bridge_hooks.dart';

void main(List<String> args) async {
  await build(args, (input, output) async {
    await const FlutterRustBridgeNativeAssetsBuilder(
      assetName: 'core/native/frb_generated.io.dart',
      cratePath: 'rust/hostel_core',
    ).run(input: input, output: output);
  });
}
