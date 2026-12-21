import 'dart:async';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/network/app_error_handler.dart';

/// Uploads the full avatar PNG (and optional 128px thumbnail in parallel) to
/// the `avatars` bucket and returns the cache-busted public URL carrying
/// `has_thumb=1` strictly when the thumbnail upload succeeded.
Future<String> uploadAvatarAssets({
  required SupabaseClient client,
  required String userId,
  required Uint8List fullBytes,
  Uint8List? thumbBytes,
  required String thumbErrorSource,
  Duration timeout = const Duration(seconds: 15),
}) async {
  final filePath = '${userId}_avatar.png';
  final thumbPath = '${userId}_avatar_thumb.png';
  final bucket = client.storage.from('avatars');

  final fullUpload = bucket
      .uploadBinary(
        filePath,
        fullBytes,
        fileOptions: const FileOptions(upsert: true, contentType: 'image/png'),
      )
      .timeout(timeout);

  final thumbUpload = thumbBytes == null
      ? Future<bool>.value(false)
      : bucket
            .uploadBinary(
              thumbPath,
              thumbBytes,
              fileOptions: const FileOptions(
                upsert: true,
                contentType: 'image/png',
              ),
            )
            .timeout(timeout)
            .then((_) => true)
            .catchError((Object thumbError) {
              reportAppError(thumbError, source: thumbErrorSource);
              return false;
            });

  final uploadResults = await Future.wait<Object?>([fullUpload, thumbUpload]);
  final hasThumb = uploadResults[1] == true;

  final baseUri = Uri.parse(bucket.getPublicUrl(filePath));
  final queryParams = <String, String>{
    ...baseUri.queryParameters,
    't': '${DateTime.now().millisecondsSinceEpoch}',
  };
  if (hasThumb) {
    queryParams['has_thumb'] = '1';
  } else {
    queryParams.remove('has_thumb');
  }
  return baseUri.replace(queryParameters: queryParams).toString();
}
