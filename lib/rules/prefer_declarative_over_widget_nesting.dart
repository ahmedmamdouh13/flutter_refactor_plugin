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
    DiagnosticReporter reporter,
    CustomLintContext context,
  ) {
    context.registry.addInstanceCreationExpression((node) {
      // 1. Check if the widget is created inside a method that returns a Widget.
      final method = node.thisOrAncestorOfType<MethodDeclaration>();
      if (method == null) return;

      final returnTypeAnnotation = method.returnType;
      if (returnTypeAnnotation == null) return;

      final returnTypeName = returnTypeAnnotation.toSource();
      if (!returnTypeName.contains('Widget')) {
        return;
      }

      // 2. Check if this widget instantiation is problematic
      if (_WidgetDetector.shouldReport(node)) {
        reporter.atNode(node, _code);
      }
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
    // Prevent conflicting edits by skipping nested violations
    // We only apply the fix to the outermost widget in a nested chain
    final isNested = others.any((other) {
      if (other.errorCode.name != 'prefer_declarative_over_widget_nesting') {
        return false;
      }
      if (other.source != analysisError.source) return false;

      final otherStart = other.offset;
      final otherEnd = otherStart + other.length;
      final myStart = analysisError.offset;
      final myEnd = myStart + analysisError.length;

      return otherStart <= myStart &&
          otherEnd >= myEnd &&
          (otherStart < myStart || otherEnd > myEnd);
    });

    if (isNested) return;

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

        // Try smart naming first
        final smartName = _SmartNamer.getSuggestedName(node);
        if (smartName != null) {
          methodName = smartName;
        } else if (parameterName != null &&
            parameterName != 'child' &&
            parameterName != 'children') {
          final capitalized = parameterName.substring(0, 1).toUpperCase() +
              parameterName.substring(1);
          methodName = '_build$capitalized';
        } else {
          methodName = '_build$widgetName';
        }

        // Coordinate naming with other violations in the same class to avoid collisions
        // during batch fixes (Fix All).
        final violationCollector = _ViolationCollector();
        classDeclaration.visitChildren(violationCollector);

        // Filter violations to only those that would generate the SAME name
        final conflictingViolations = <InstanceCreationExpression>[];
        for (final violation in violationCollector.violations) {
          String? vSmartName = _SmartNamer.getSuggestedName(violation);
          String vMethodName;

          if (vSmartName != null) {
            vMethodName = vSmartName;
          } else {
            // Fallback logic for violation
            final vTypeIdentifier = violation.constructorName.type.name;
            final vWidgetName = vTypeIdentifier.lexeme;

            String? vParameterName;
            final vParent = violation.parent;
            if (vParent is NamedExpression) {
              vParameterName = vParent.name.label.name;
            }

            if (vParameterName != null &&
                vParameterName != 'child' &&
                vParameterName != 'children') {
              final vCapitalized =
                  vParameterName.substring(0, 1).toUpperCase() +
                      vParameterName.substring(1);
              vMethodName = '_build$vCapitalized';
            } else {
              vMethodName = '_build$vWidgetName';
            }
          }

          // Use original methodName (base name) for comparison
          if (vMethodName == methodName) {
            conflictingViolations.add(violation);
          }
        }

        // Sort by offset to be deterministic
        conflictingViolations.sort((a, b) => a.offset.compareTo(b.offset));

        // Find index of current node
        final index = conflictingViolations.indexOf(node);

        // Simulate name allocation for all conflicting violations up to current index
        final allocatedNames = <String>{};

        String myAllocatedName = methodName;

        for (int i = 0; i < conflictingViolations.length; i++) {
          String candidate = methodName; // Start with base name
          int s = 1; // Suffix counter

          // Loop until we find a free name
          while (true) {
            bool collision = false;

            // Check existing members
            if (classDeclaration.members.any(
              (m) => m is MethodDeclaration && m.name.lexeme == candidate,
            )) {
              collision = true;
            }

            // Check names allocated to previous violations in this batch
            if (allocatedNames.contains(candidate)) {
              collision = true;
            }

            if (!collision) {
              break;
            }

            // Try next suffix
            // Standard dart convention: name, name2, name3...
            // So if s=1, suffix is empty? No, usually suffix starts at 2.
            // But my loop above used 1.
            // Let's stick to: name, name2, name3.
            candidate = '$methodName${s + 1}';
            s++;
          }

          allocatedNames.add(candidate);

          if (i == index) {
            myAllocatedName = candidate;
            break;
          }
        }

        methodName = myAllocatedName;

        // Determine return type
        String returnType = 'Widget';
        if (parent is NamedExpression) {
          // Access the parameter element via the label's element (or staticElement if old version)
          final paramElement = parent.name.label.element;
          if (paramElement is VariableElement) {
            final type = paramElement.type;
            final typeName = type.getDisplayString();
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
          final type = param.type.getDisplayString();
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

class _ViolationCollector extends RecursiveAstVisitor<void> {
  final List<InstanceCreationExpression> violations = [];

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    if (_WidgetDetector.shouldReport(node)) {
      violations.add(node);
      // Don't recurse into children of reported nodes to match lint behavior
      // (avoid nested flagging)
      return;
    }
    super.visitInstanceCreationExpression(node);
  }
}

class _WidgetDetector {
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
    'RichText',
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
    'TextSpan',
  };

  static bool shouldReport(InstanceCreationExpression node) {
    // If parent is ReturnStatement or ExpressionFunctionBody, it's the root return.
    final parent = node.parent;
    if (parent is ReturnStatement || parent is ExpressionFunctionBody) {
      return false;
    }

    // Check if the created object is actually a Widget or InlineSpan (like TextSpan).
    final type = node.constructorName.type.type ?? node.staticType;
    if (type is InterfaceType) {
      if (!_isWidget(type) && !_isInlineSpan(type)) {
        return false;
      }

      // Determine if this widget is structural using element type hierarchy
      if (_isStructuralWidget(type)) {
        return false;
      }
    } else {
      // Fallback: If type is not resolved, maybe check name?
      final typeName = node.constructorName.type.name.lexeme;

      if (_ignoredNonWidgets.contains(typeName)) {
        return false;
      }

      if (_structuralWidgets.contains(typeName)) {
        return false;
      }
    }

    // Check if it's in a relevant slot (Named Argument or List)
    bool shouldFlag = false;

    if (parent is ListLiteral) {
      shouldFlag = true;
    } else if (parent is NamedExpression) {
      shouldFlag = true;
    }

    if (shouldFlag) {
      // Check if the parent widget is structural.
      final parentWidget =
          node.parent?.thisOrAncestorOfType<InstanceCreationExpression>();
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
          return false;
        }
      } else {
        // If parent is not a widget (e.g. ListLiteral in a variable), maybe don't flag?
        // But the lint logic was: "if parentWidget != null ... if (!isParentStructural) return".
        // If parentWidget is null (e.g. ListLiteral assigned to var), the lint proceeded to report.
      }

      return true;
    }

    return false;
  }

  static bool _isStructuralWidget(InterfaceType type) {
    if (_structuralWidgets.contains(type.element.name)) {
      return true;
    }

    if (!_isWidget(type)) {
      return false;
    }

    if (_hasAncestor(type, 'MultiChildRenderObjectWidget') ||
        _hasAncestor(type, 'SingleChildRenderObjectWidget') ||
        _hasAncestor(type, 'ScrollView') ||
        _hasAncestor(type, 'Flow')) {
      return true;
    }

    return false;
  }

  static bool _isWidget(InterfaceType type) {
    return _hasAncestor(type, 'Widget');
  }

  static bool _isInlineSpan(InterfaceType type) {
    return _hasAncestor(type, 'InlineSpan');
  }

  static bool _hasAncestor(InterfaceType type, String ancestorName) {
    InterfaceType? t = type;
    while (t != null) {
      if (t.element.name == ancestorName) return true;
      t = t.superclass;
    }
    return false;
  }
}

class _SmartNamer {
  static String? getSuggestedName(InstanceCreationExpression node) {
    // Determine type and constructor name robustly
    // Note: In newer analyzer versions, use .name (Token) or .name2 (Token)
    String typeName = node.constructorName.type.name.lexeme;
    String? constructorName = node.constructorName.name?.name;
    final prefix = node.constructorName.type.importPrefix?.name.lexeme;

    if (constructorName == null && prefix != null) {
      // Check if prefix looks like a class (Capitalized)
      if (prefix.isNotEmpty && prefix[0].toUpperCase() == prefix[0]) {
        // Assume Image.asset where Image is prefix
        typeName = prefix;
        constructorName = node.constructorName.type.name.lexeme;
      }
    }

    // 1. Text('Content') or Text(l10n.title)
    if (typeName == 'Text') {
      final args = node.argumentList.arguments;
      if (args.isNotEmpty) {
        final first = args.first;
        final extracted = _extractStringFromExpression(first);
        if (extracted != null) return _formatName(extracted, 'Text');
      }
    }

    // 2. Icon(Icons.name)
    if (typeName == 'Icon') {
      final args = node.argumentList.arguments;
      if (args.isNotEmpty) {
        final first = args.first;
        final extracted = _extractStringFromExpression(first);
        if (extracted != null) return _formatName(extracted, 'Icon');
      }
    }

    // 3. Buttons with Text/Icon child/icon
    if (typeName.contains('Button') ||
        typeName == 'InkWell' ||
        typeName == 'GestureDetector') {
      Expression? contentWidget;
      contentWidget = _findNamedArgument(node, 'child');
      if (contentWidget == null && typeName == 'IconButton') {
        contentWidget = _findNamedArgument(node, 'icon');
      }

      if (contentWidget is InstanceCreationExpression) {
        final childType = contentWidget.constructorName.type.name.lexeme;

        // If child is Text
        if (childType == 'Text') {
          final args = contentWidget.argumentList.arguments;
          if (args.isNotEmpty) {
            final first = args.first;
            final extracted = _extractStringFromExpression(first);
            if (extracted != null) return _formatName(extracted, typeName);
          }
        }

        // If child is Icon
        if (childType == 'Icon') {
          final args = contentWidget.argumentList.arguments;
          if (args.isNotEmpty) {
            final first = args.first;
            final extracted = _extractStringFromExpression(first);
            if (extracted != null) return _formatName(extracted, typeName);
          }
        }
      }
    }

    // 4. Image.asset('path')
    if (typeName == 'Image') {
      if (constructorName == 'asset') {
        final args = node.argumentList.arguments;
        if (args.isNotEmpty) {
          final first = args.first;
          if (first is SimpleStringLiteral) {
            final path = first.value;
            final filename = path.split('/').last.split('.').first;
            return _formatName(filename, 'Image');
          }
        }
      }
    }

    // 5. Generic Strategy for Custom Widgets
    // Look for specific named arguments that might contain content
    final contentArgNames = [
      'title',
      'heading',
      'label',
      'content',
      'text',
      'message',
      'caption',
      'subtitle',
    ];

    for (final argName in contentArgNames) {
      final arg = _findNamedArgument(node, argName);
      if (arg != null) {
        final extracted = _extractStringFromExpression(arg);
        if (extracted != null) {
          return _formatName(extracted, typeName);
        }
      }
    }

    return null;
  }

  static Expression? _findNamedArgument(
    InstanceCreationExpression node,
    String name,
  ) {
    for (final arg in node.argumentList.arguments) {
      if (arg is NamedExpression && arg.name.label.name == name) {
        return arg.expression;
      }
    }
    return null;
  }

  static String? _extractStringFromExpression(Expression expression) {
    if (expression is SimpleStringLiteral) {
      return expression.value;
    } else if (expression is PrefixedIdentifier) {
      return expression.identifier.name;
    } else if (expression is PropertyAccess) {
      return expression.propertyName.name;
    } else if (expression is SimpleIdentifier) {
      return expression.name;
    } else if (expression is InstanceCreationExpression) {
      // Recursive check for Text/Icon inside the argument?
      // e.g. title: Text('foo')
      final typeName = expression.constructorName.type.name.lexeme;
      if (typeName == 'Text') {
        final args = expression.argumentList.arguments;
        if (args.isNotEmpty) {
          final first = args.first;
          return _extractStringFromExpression(first);
        }
      }
    }
    return null;
  }

  static String _formatName(String content, String suffix) {
    final sanitized = content.replaceAll(RegExp(r'[^a-zA-Z0-9\s]'), '');
    final parts = sanitized.split(RegExp(r'\s+'));
    final sb = StringBuffer('_build');

    for (final part in parts) {
      if (part.isEmpty) continue;
      sb.write(part[0].toUpperCase() + part.substring(1).toLowerCase());
    }

    sb.write(suffix);
    return sb.toString();
  }
}
