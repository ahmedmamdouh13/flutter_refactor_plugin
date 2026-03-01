* [ ] `_WidgetVisitor` flags `MyCustomWidget` in any named parameter

* [ ] `_WidgetVisitor` flags `MyCustomWidget` in any list (e.g., `children`)

* [ ] `_WidgetVisitor` does NOT flag `Column`, `Row`, `Padding` (structural widgets)

* [ ] `_ExtractWidgetMethodFix` generates `_buildMyParam` for `myParam: ...`

* [ ] `_ExtractWidgetMethodFix` generates `_buildMyWidget` for `children: [MyWidget(...)]`

* [ ] `_ExtractWidgetMethodFix` correctly infers return type from parameter definition (e.g. `PreferredSizeWidget`)

* [ ] Verify `dart run custom_lint --fix` on `example/lib/main.dart` produces expected refactoring

