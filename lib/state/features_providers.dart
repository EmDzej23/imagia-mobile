import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/features_api.dart';
import 'auth_controller.dart';

final featuresApiProvider =
    Provider<FeaturesApi>((ref) => FeaturesApi(ref.watch(apiClientProvider)));

/// In-app max output resolution (long side, px). Cached for the session; null
/// if unknown (render then falls back to the plan's default size).
final maxResolutionProvider = FutureProvider<int?>(
    (ref) => ref.watch(featuresApiProvider).maxResolution());

/// The collage download's long side (cached for the session; null if unknown).
final collageExportLongProvider = FutureProvider<int?>(
    (ref) => ref.watch(featuresApiProvider).collageExportLong());

/// Collage mode offered to this user? (cached for the session; false if unknown).
final collageEnabledProvider = FutureProvider<bool>(
    (ref) => ref.watch(featuresApiProvider).collageEnabled());
