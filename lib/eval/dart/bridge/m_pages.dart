import 'package:d4rt/d4rt.dart';
import 'package:mangayomi/eval/dart/bridge/bridge_cast.dart';
import 'package:mangayomi/eval/model/m_manga.dart';
import 'package:mangayomi/eval/model/m_pages.dart';

class MPagesBridge {
  final mPageBridgedClass = BridgedClass(
    nativeType: MPages,
    name: 'MPages',
    constructors: {
      '': (visitor, positionalArgs, namedArgs) {
        return MPages(
          list: asBridgedList<MManga>(positionalArgs[0], 'MPages.list') ?? [],
          hasNextPage: positionalArgs[1] as bool,
        );
      },
    },
    getters: {
      'list': (visitor, target) => (target as MPages).list,
      'hasNextPage': (visitor, target) => (target as MPages).hasNextPage,
    },
    setters: {
      'list': (visitor, target, value) => (target as MPages).list =
          asBridgedList<MManga>(value, 'MPages.list') ?? [],
      'hasNextPage': (visitor, target, value) =>
          (target as MPages).hasNextPage = value as bool,
    },
  );
  void registerBridgedClasses(D4rt interpreter) {
    interpreter.registerBridgedClass(
      mPageBridgedClass,
      'package:mangayomi/bridge_lib.dart',
    );
  }
}
