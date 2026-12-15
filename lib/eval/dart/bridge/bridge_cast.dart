import 'dart:collection';

import 'package:d4rt/d4rt.dart';

/// Casts what an extension assigned to a list-typed bridged property, and says
/// something useful when it is not a list.
///
/// The interpreter's own message for a failed cast names two Dart types and
/// stops there. Worse, when the assignment happens inside a callback the
/// interpreter reports it against whatever bridged method was running the
/// callback, so `manga.chapters = xs.toList` inside a `forEach` surfaces as
/// "Native error during bridged method call 'forEach' on List: type
/// 'BridgedMethodCallable' is not a subtype of type 'List<dynamic>?'". That
/// names neither the property nor the mistake, and the extension author has no
/// way to work back to the line.
///
/// The interpreter only unwraps a bridged object when it is itself a call
/// argument, so `[MChapter(...)]` or `xs.map((x) => MChapter(...)).toList()`
/// hold [BridgedInstance]s, not chapters. A plain `cast` would hand the app a
/// list that throws on first read, hence the unwrapping view. It stays a view
/// rather than a copy so that a list the script keeps filling after the
/// assignment still ends up whole.
List<T>? asBridgedList<T>(Object? value, String property) {
  if (value == null) return null;
  if (value is List<T>) return value;
  if (value is List) return _UnwrappedList<T>(value);
  if (value is Callable) {
    throw ArgumentError(
      '$property expects a list, and was given a method rather than the '
      'result of calling one. A missing () is the usual cause, as in '
      '`$property = something.toList` instead of `$property = '
      'something.toList()`.',
    );
  }
  throw ArgumentError(
    '$property expects a list, and was given ${value.runtimeType}.',
  );
}

/// [asBridgedList]'s view: reads unwrap, writes go to the script's own list.
class _UnwrappedList<T> extends ListBase<T> {
  _UnwrappedList(this._source);

  final List _source;

  @override
  int get length => _source.length;

  @override
  set length(int newLength) => _source.length = newLength;

  @override
  T operator [](int index) {
    final element = _source[index];
    return (element is BridgedInstance ? element.nativeObject : element) as T;
  }

  @override
  void operator []=(int index, T value) => _source[index] = value;

  @override
  void add(T element) => _source.add(element);
}

/// The map equivalent of [asBridgedList], for the same reason.
Map<K, V>? asBridgedMap<K, V>(Object? value, String property) {
  if (value == null) return null;
  if (value is Map) return value.cast<K, V>();
  if (value is Callable) {
    throw ArgumentError(
      '$property expects a map, and was given a method rather than the result '
      'of calling one. A missing () is the usual cause.',
    );
  }
  throw ArgumentError(
    '$property expects a map, and was given ${value.runtimeType}.',
  );
}
