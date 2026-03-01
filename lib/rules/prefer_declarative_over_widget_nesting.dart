import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/listener.dart';
import 'package:custom_lint_builder/custom_lint_builder.dart';
// AnalysisError is in analyzer/error/error.dart
// But LintCode might be ambiguous. Let's hide LintCode from analyzer/error/error.dart if it's there?
// Actually LintCode is in custom_lint_builder (re-exported from custom_lint_core).
// It seems `analyzer/error/error.dart` might be exporting something conflicting or I need to import it carefully.
// The error says: 'LintCode' is imported from both 'package:analyzer/src/dart/error/lint_codes.dart' and 'package:custom_lint_core/src/lint_codes.dart'.
// 'package:analyzer/error/error.dart' exports 'ErrorCode' but maybe not LintCode directly, but let's check.
// Actually the error message says it's imported from `package:analyzer/src/dart/error/lint_codes.dart` which is internal?
// Wait, `analyzer` package exposes `LintCode` too?
// I should hide LintCode from analyzer import.

import 'package:analyzer/error/error.dart' hide LintCode;

class PreferDeclarativeOverWidgetNesting extends DartLintRule {
  const PreferDeclarativeOverWidgetNesting() : super(code: _code);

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
    ErrorReporter reporter,
    CustomLintContext context,
  ) {
    context.registry.addMethodDeclaration((node) {
      // 1. Check return type to decide if we should analyze this method.
      // We analyze any method that returns a Widget (or subtype).
      final returnTypeAnnotation = node.returnType;
      if (returnTypeAnnotation == null) return;

      final returnTypeName = returnTypeAnnotation.toSource();
      if (!returnTypeName.contains('Widget')) {
        return;
      }

      // 2. Traverse the body to find problematic widget instantiations
      final visitor = _WidgetVisitor(reporter, _code);
      node.body.visitChildren(visitor);
    });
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
    context.registry.addInstanceCreationExpression((node) {
      try {
        // Check if this node is the one reported by the lint
        if (analysisError.sourceRange.offset != node.offset ||
            analysisError.sourceRange.length != node.length) {
          return;
        }

        // Find the enclosing ClassDeclaration to insert the method
        final classDeclaration = node.thisOrAncestorOfType<ClassDeclaration>();
        if (classDeclaration == null) return;

        // Determine the widget name
        final typeIdentifier = node.constructorName.type.name;
        final widgetName = typeIdentifier.lexeme;

        // Determine the parameter name context
        String? parameterName;
        final parent = node.parent;
        if (parent is NamedExpression) {
          parameterName = parent.name.label.name;
        }

        // Determine the new method name
        String methodName;
        if (parameterName != null &&
            parameterName != 'child' &&
            parameterName != 'children') {
          final capitalized =
              parameterName.substring(0, 1).toUpperCase() +
              parameterName.substring(1);
          methodName = '_build$capitalized';
        } else {
          methodName = '_build$widgetName';
        }

        // Resolve name collisions
        // Check if method exists in class
        int suffix = 1;
        final originalName = methodName;
        while (classDeclaration.members.any(
          (m) => m is MethodDeclaration && m.name.lexeme == methodName,
        )) {
          methodName = '$originalName$suffix';
          suffix++;
        }

        // Determine return type
        String returnType = 'Widget';
        if (parent is NamedExpression) {
          // Access the parameter element via the label's element (or staticElement if old version)
          final paramElement = parent.name.label.element;
          if (paramElement is VariableElement) {
            final type = paramElement.type;
            final typeName = type.getDisplayString(withNullability: false);
            returnType = typeName;
          }
        }

        // Check if context is needed
        final widgetCode = node.toSource();
        final visitor = _UsedVariableVisitor();
        node.visitChildren(visitor);

        final parameters = <VariableElement>[];
        final arguments = <String>[];

        // Sort variables by their position in the source code to maintain a natural order
        final sortedVariables = visitor.usedVariables.toList()
          ..sort((a, b) {
            int offsetA = 0;
            int offsetB = 0;
            try {
              offsetA = (a as dynamic).nameOffset;
            } catch (_) {}
            try {
              offsetB = (b as dynamic).nameOffset;
            } catch (_) {}
            return offsetA.compareTo(offsetB);
          });

        for (final element in sortedVariables) {
          // Filter out variables declared inside the extracted widget
          // Check if the variable declaration is within the range of the widget being extracted
          int offset = -1;
          try {
            offset = (element as dynamic).nameOffset;
          } catch (_) {}

          if (offset >= node.offset && offset < node.end) {
            continue;
          }

          final name = element.name;
          if (name == null) continue;

          parameters.add(element);
          arguments.add(name);
        }

        final sb = StringBuffer();
        sb.write('$returnType $methodName(');
        for (int i = 0; i < parameters.length; i++) {
          final param = parameters[i];
          final type = param.type.getDisplayString(withNullability: true);
          if (i > 0) sb.write(', ');
          sb.write('$type ${param.name!}');
        }
        sb.write(')');
        final methodSignature = sb.toString();

        final callSb = StringBuffer();
        callSb.write('$methodName(');
        callSb.write(arguments.join(', '));
        callSb.write(')');
        final methodCall = callSb.toString();

        final changeBuilder = reporter.createChangeBuilder(
          message: 'Extract widget to method',
          priority: 1,
        );

        changeBuilder.addDartFileEdit((builder) {
          // 1. Replace the widget instantiation with the method call
          builder.addSimpleReplacement(node.sourceRange, methodCall);

          // 2. Insert the new method at the end of the class
          final insertOffset = classDeclaration.rightBracket.offset;
          builder.addSimpleInsertion(
            insertOffset,
            '\n\n  $methodSignature {\n    return $widgetCode;\n  }',
          );
        });
      } catch (e) {
        // Fail silently if something goes wrong, but at least don't crash the plugin
        print('Error in _ExtractWidgetMethodFix: $e');
      }
    });
  }
}

class _UsedVariableVisitor extends RecursiveAstVisitor<void> {
  final Set<VariableElement> usedVariables = {};

  @override
  void visitNamedExpression(NamedExpression node) {
    // Only visit the expression, not the label (name)
    // The label is just the parameter name, not a variable usage from the scope.
    node.expression.accept(this);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (node.inDeclarationContext()) return;

    // Check if parent is a Label, if so, it's a named parameter label, not a variable usage.
    if (node.parent is Label) return;

    // Attempt to resolve the element safely
    // Use dynamic to avoid linter errors about missing getters if types are confused
    Element? element;
    try {
      element = (node as dynamic).element;
    } catch (_) {}

    if (element == null) {
      try {
        element = (node as dynamic).staticElement;
      } catch (_) {}
    }

    if (element is VariableElement) {
      // Check if it is a local variable or parameter
      if (element is LocalVariableElement ||
          element is FormalParameterElement) {
        // Extra check: If the element belongs to a Constructor, it's a named parameter label
        // (because we are in a method body, not a constructor body).
        // Named parameter labels resolve to the constructor's parameter element.
        if (element.enclosingElement is ConstructorElement) {
          return;
        }

        usedVariables.add(element);
      }
    }
  }

  @override
  void visitLabel(Label node) {
    // Do not visit labels (used in NamedExpression or break/continue targets)
  }
}

class _WidgetVisitor extends RecursiveAstVisitor<void> {
  final ErrorReporter reporter;
  final LintCode code;

  _WidgetVisitor(this.reporter, this.code);

  static const _structuralWidgets = {
    'MaterialApp',
    'Scaffold',
    'Column',
    'Row',
    'Stack',
    'Padding',
    'Center',
    'Align',
    'SizedBox',
    'Expanded',
    'Flexible',
    'Spacer',
    'SafeArea',
    'SingleChildScrollView',
    'ListView',
    'GridView',
    'Wrap',
    'ConstrainedBox',
    'AspectRatio',
    'FractionallySizedBox',
    'IntrinsicHeight',
    'IntrinsicWidth',
    'CustomScrollView',
    'NestedScrollView',
    'IndexedStack',
    'PageView',
    'RichText', // Explicitly added as it behaves structurally for TextSpans
    // Add other structural widgets as needed
  };

  static const _ignoredNonWidgets = {
    'EdgeInsets',
    'EdgeInsetsGeometry',
    'EdgeInsetsDirectional',
    'Color',
    'Colors',
    'TextStyle',
    'BoxDecoration',
    'BorderRadius',
    'InputDecoration',
    'IconData',
    'Key',
    'GlobalKey',
    'ValueKey',
    'TextEditingController',
    'FocusNode',
    'ScrollController',
    'AnimationController',
    'Curve',
    'Curves',
    'Duration',
    'Alignment',
    'AlignmentGeometry',
    'AlignmentDirectional',
    'TextTheme',
    'ThemeData',
    'ColorScheme',
    'Locale',
    'TextDirection',
    'Border',
    'BorderSide',
    'Matrix4',
    'Offset',
    'Size',
    'Rect',
    'Paint',
    'Path',
    'Canvas',
    'TextPainter',
    'TextSpan', // Wait, TextSpan IS flagged if we want to extract it? No, user said "TextSpan is NOT a widget" but "RichText... didn't work".
    // RichText contains TextSpans. If TextSpans are nested deep, maybe we WANT to extract them?
    // The user said: "I want the fix to be smarter... provide raw materials".
    // And later: "It didn't work for this example: RichText(children: [TextSpan...])".
    // This implies they WANTED it to work (i.e. flag and fix).
    // But TextSpan is NOT a Widget. It is an InlineSpan.
    // My code checks `!_isWidget(type) && !_isInlineSpan(type)`.
    // So TextSpan (which is InlineSpan) will NOT be excluded. It will be processed.
    // And since TextSpan is not in `_structuralWidgets`, it will be flagged if parent is structural.
    // RichText IS structural. So TextSpan inside RichText will be flagged. This is CORRECT.
    // So I should NOT add TextSpan to _ignoredNonWidgets.
  };

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    // If parent is ReturnStatement or ExpressionFunctionBody, it's the root return.
    final parent = node.parent;
    if (parent is ReturnStatement || parent is ExpressionFunctionBody) {
      super.visitInstanceCreationExpression(node);
      return;
    }

    // Check if the created object is actually a Widget or InlineSpan (like TextSpan).
    // We don't want to flag EdgeInsets, BoxDecoration, etc.
    final type = node.constructorName.type.type ?? node.staticType;
    if (type is InterfaceType) {
      if (!_isWidget(type) && !_isInlineSpan(type)) {
        super.visitInstanceCreationExpression(node);
        return;
      }

      // Determine if this widget is structural using element type hierarchy
      if (_isStructuralWidget(type)) {
        super.visitInstanceCreationExpression(node);
        return;
      }
    } else {
      // Fallback: If type is not resolved, maybe check name?
      final typeName = node.constructorName.type.name.lexeme;

      if (_ignoredNonWidgets.contains(typeName)) {
        super.visitInstanceCreationExpression(node);
        return;
      }

      if (_structuralWidgets.contains(typeName)) {
        super.visitInstanceCreationExpression(node);
        return;
      }
    }

    // Check if it's in a relevant slot (Named Argument or List)
    bool shouldFlag = false;

    if (parent is ListLiteral) {
      shouldFlag = true;
    } else if (parent is NamedExpression) {
      // We flag named arguments generally, except maybe 'child' of structural widgets?
      // No, if it's structural, we visit its children.
      // If the child is NOT structural (e.g. Text), we flag it.
      // So yes, flag it.
      shouldFlag = true;
    }

    if (shouldFlag) {
      // Check if the parent widget is structural.
      // If the parent widget is NOT structural (e.g. it's a presentation widget like AppBar or Container),
      // then nesting another presentation widget inside it is usually fine (composition).
      // We only want to flag presentation widgets inside LAYOUT (structural) widgets.
      final parentWidget = node.parent
          ?.thisOrAncestorOfType<InstanceCreationExpression>();
      if (parentWidget != null) {
        final parentType = parentWidget.constructorName.type.type;
        bool isParentStructural = false;

        if (parentType is InterfaceType) {
          isParentStructural = _isStructuralWidget(parentType);
        } else {
          final parentTypeName = parentWidget.constructorName.type.name.lexeme;
          isParentStructural = _structuralWidgets.contains(parentTypeName);
        }

        if (!isParentStructural) {
          // Parent is NOT structural. So it's likely a presentation widget.
          // Don't flag this node.
          return;
        }
      }

      reporter.atNode(node, code);
      // Do not recurse into flagged widgets to avoid flagging their children
      // and creating nested extraction suggestions that might conflict.
      return;
    }

    super.visitInstanceCreationExpression(node);
  }

  bool _isStructuralWidget(InterfaceType type) {
    // Check if the type is explicitly in our list first (fast path)
    if (_structuralWidgets.contains(type.element.name)) {
      return true;
    }

    // Check inheritance hierarchy for common structural base classes
    // Note: We can't easily check for RenderObjectWidget directly without type resolution of Flutter packages,
    // but usually checking known structural names is a good start.
    // However, to be more general, we can look for specific keywords or patterns if we can't resolve the full hierarchy.
    // Or we can rely on the fact that most layout widgets extend MultiChildRenderObjectWidget or SingleChildRenderObjectWidget.

    // For now, let's stick to the set but we can expand the logic here.
    // For example, TextSpan is NOT a widget, but it might be used inside RichText.
    // RichText is a MultiChildRenderObjectWidget, so it IS structural.
    // The issue reported was about TextSpan.
    // TextSpan is NOT a Widget. It's an InlineSpan.
    // If the node returns something that is NOT a Widget, we shouldn't flag it as a "Widget" nesting issue.
    // But our lint is for "InstanceCreationExpression", which could be anything.

    // We should check if the created object is actually a Widget.
    if (!_isWidget(type)) {
      return false; // Don't flag non-widgets (like TextSpan)
    }

    // Check for MultiChildRenderObjectWidget or SingleChildRenderObjectWidget
    if (_hasAncestor(type, 'MultiChildRenderObjectWidget') ||
        _hasAncestor(type, 'SingleChildRenderObjectWidget') ||
        _hasAncestor(type, 'ScrollView') || // ListViews, etc.
        _hasAncestor(type, 'Flow')) {
      return true;
    }

    return false;
  }

  bool _isWidget(InterfaceType type) {
    return _hasAncestor(type, 'Widget');
  }

  bool _isInlineSpan(InterfaceType type) {
    return _hasAncestor(type, 'InlineSpan');
  }

  bool _hasAncestor(InterfaceType type, String ancestorName) {
    InterfaceType? t = type;
    while (t != null) {
      if (t.element.name == ancestorName) return true;
      t = t.superclass;
    }
    return false;
  }
}
