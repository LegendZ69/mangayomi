import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:mangayomi/utils/error_toast.dart';
import 'package:win32_registry/win32_registry.dart';

import 'protocol.dart';

final _hive = CURRENT_USER;

class WindowsProtocolHandler extends ProtocolHandler {
  @override
  void register(String scheme, {String? executable, List<String>? arguments}) {
    if (defaultTargetPlatform != TargetPlatform.windows) return;

    final prefix = regPrefix(scheme);
    final capitalized = scheme[0].toUpperCase() + scheme.substring(1);
    final cmd = command(executable ?? Platform.resolvedExecutable, arguments);

    // Runs before runApp: a registry write that fails must cost the links,
    // not the launch.
    try {
      final rootKey = _hive.create(prefix);
      rootKey.setValue('', RegistryValue.string('URL:$capitalized'));
      rootKey.setValue('URL Protocol', RegistryValue.string(''));
      rootKey
          .create(r'shell\open\command')
          .setValue('', RegistryValue.string(cmd));
    } catch (e, stack) {
      recordError(e, stack: stack, source: 'url_protocol');
    }
  }

  @override
  void unregister(String scheme) {
    if (defaultTargetPlatform != TargetPlatform.windows) return;

    _hive.removeSubkey(regPrefix(scheme));
  }

  // Not a raw string: the scheme has to be interpolated.
  @visibleForTesting
  String regPrefix(String scheme) => 'SOFTWARE\\Classes\\$scheme';

  // The executable is quoted too, as an install path usually has spaces
  // (C:\Program Files\...).
  @visibleForTesting
  String command(String executable, List<String>? arguments) =>
      '"$executable" ${getArguments(arguments).map(_sanitize).join(' ')}';

  String _sanitize(String value) {
    value = value.replaceAll(r'%s', '%1').replaceAll(r'"', '\\"');
    return '"$value"';
  }
}
