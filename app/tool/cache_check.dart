// ignore_for_file: avoid_print
import "package:cycani/data/catalog_cache.dart";

Future<void> main() async {
  final c = CatalogCache.instance;
  var calls = 0;
  Future<String> load() async {
    calls++;
    await Future<void>.delayed(const Duration(milliseconds: 30));
    return "value";
  }
  print("start");
  final results = await Future.wait([
    c.remember<String>("k", load),
    c.remember<String>("k", load),
    c.remember<String>("k", load),
  ]).timeout(const Duration(seconds: 5));
  print("results=$results calls=$calls");
  final again = await c.remember<String>("k", load).timeout(const Duration(seconds: 3));
  print("again=$again calls=$calls");
  c.invalidate("k");
  final after = await c.remember<String>("k", load).timeout(const Duration(seconds: 3));
  print("after=$after calls=$calls");
  print("peek=${c.peek<String>("missing")}");
}
