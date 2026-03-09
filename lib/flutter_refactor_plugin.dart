import 'package:custom_lint_builder/custom_lint_builder.dart';
import 'package:flutter_refactor_plugin/rules/prefer_declarative_over_widget_nesting.dart';

PluginBase createPlugin() => _RefactorPlugin();

class _RefactorPlugin extends PluginBase {
  @override
  List<LintRule> getLintRules(CustomLintConfigs configs) {
    // print("DEBUG: RefactorPlugin loaded!");
    return [
      PreferDeclarativeOverWidgetNesting(),
    ];
  }
}
