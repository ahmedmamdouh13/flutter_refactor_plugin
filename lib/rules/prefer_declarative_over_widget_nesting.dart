import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/error/listener.dart';
import 'package:custom_lint_builder/custom_lint_builder.dart';
import 'package:analyzer/error/error.dart' hide LintCode;
import '../services/rust_linter_service.dart';

class PreferDeclarativeOverWidgetNesting extends DartLintRule {
  PreferDeclarativeOverWidgetNesting() : super(code: _code) {
    // Kick off async resolution of binary path.
    // The first few runs might use the synchronous fallback, which is fine.
    RustLinterService.instance.ensureInitialized();
  }

  static const _code = LintCode(
    name: 'prefer_declarative_over_widget_nesting',
    problemMessage:
        'Avoid implementing styling and presentation logic inside layout widgets. '
        'Child widgets must encapsulate their own styling in separate helpers.',
    correctionMessage:
        'Extract this widget into a separate helper method or class (e.g., _buildMyWidget).',
  );

  @override
  void run(
    CustomLintResolver resolver,
    DiagnosticReporter reporter,
    CustomLintContext context,
  ) {
    context.registry.addCompilationUnit((unit) {
      _runRustLinter(resolver, reporter);
    });
  }

  void _runRustLinter(
    CustomLintResolver resolver,
    DiagnosticReporter reporter,
  ) {
    final content = resolver.source.contents.data;
    final jsonErrors = RustLinterService.instance.analyzeSync(content);

    for (final error in jsonErrors) {
      final errorOffset = error['offset'] as int?;
      final errorLength = error['length'] as int?;

      if (errorOffset != null && errorLength != null) {
        reporter.atOffset(
          offset: errorOffset,
          length: errorLength,
          errorCode: _code,
        );
      }
    }
  }

  @override
  List<Fix> getFixes() => [_ExtractWidgetMethodFix()];
}

class _ExtractWidgetMethodFix extends DartFix {
  @override
  void run(
    CustomLintResolver resolver,
    ChangeReporter reporter,
    CustomLintContext context,
    AnalysisError analysisError,
    List<AnalysisError> others,
  ) {
    // Check if this error is nested within another error of the same type.
    // If so, we skip fixing it to avoid conflicting edits (ConflictingEditException).
    // We prioritize the outermost fix.
    final isNested = others.any((other) {
      if (other.errorCode.name != analysisError.errorCode.name) return false;
      if (other == analysisError) return false;

      final otherStart = other.sourceRange.offset;
      final otherEnd = other.sourceRange.offset + other.sourceRange.length;

      final thisStart = analysisError.sourceRange.offset;
      final thisEnd =
          analysisError.sourceRange.offset + analysisError.sourceRange.length;

      return otherStart <= thisStart && otherEnd >= thisEnd;
    });

    if (isNested) return;

    context.registry.addInstanceCreationExpression((node) {
      // Check if this node is the one reported by the lint
      if (analysisError.sourceRange.offset != node.offset ||
          analysisError.sourceRange.length != node.length) {
        return;
      }

      _runFix(resolver, reporter, node);
    });
  }

  void _runFix(
    CustomLintResolver resolver,
    ChangeReporter reporter,
    InstanceCreationExpression node,
  ) {
    final content = resolver.source.contents.data;

    final result = RustLinterService.instance.fixSync(
      content,
      node.offset,
      node.length,
    );

    if (result != null) {
      final replacement = result['replacement'] as String;
      final insertion = result['insertion'] as String;

      final classDeclaration = node.thisOrAncestorOfType<ClassDeclaration>();
      if (classDeclaration == null) return;

      final changeBuilder = reporter.createChangeBuilder(
        message: 'Extract widget to method (Rust)',
        priority: 1,
      );

      changeBuilder.addDartFileEdit((builder) {
        builder.addSimpleReplacement(node.sourceRange, replacement);
        final insertOffset = classDeclaration.rightBracket.offset;
        builder.addSimpleInsertion(insertOffset, insertion);
      });
    }
  }
}
