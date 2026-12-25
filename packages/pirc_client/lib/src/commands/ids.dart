import 'dart:convert';
import 'dart:math';

import 'package:meta/meta.dart';

final _random = Random.secure();

/// A random URL-safe identifier (128 bits, base64url without padding):
/// command IDs, first-send operation IDs and client IDs.
String randomId() => base64Url
    .encode(List.generate(16, (_) => _random.nextInt(256)))
    .replaceAll('=', '');

/// A request ID, the value of `X-Pirc-Request-Id`: 12 characters from `a-z0-9`,
/// one for each request that is sent. The Gateway writes it in its log, so a
/// failure seen on a device can be found there.
String newRequestId() =>
    debugRequestIds?.call() ??
    String.fromCharCodes(
      List.generate(
        12,
        (_) => _requestIdAlphabet.codeUnitAt(_random.nextInt(36)),
      ),
    );

/// Stands in for the random request IDs in tests, so that a screen that shows
/// one renders the same on every run.
@visibleForTesting
String Function()? debugRequestIds;

const _requestIdAlphabet = 'abcdefghijklmnopqrstuvwxyz0123456789';
