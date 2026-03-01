import 'package:test/test.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/analysis/utilities.dart';

void main() {
  test('repro_named_param_bug', () {
    final code = "void main() { MyHomePage(title: 'Flutter Demo Home Page'); }";
    final parseResult = parseString(content: code);
    final unit = parseResult.unit;

    // Find the 'title' identifier
    final findTitle = _FindTitleVisitor();
    unit.accept(findTitle);
    final titleNode = findTitle.titleNode;

    expect(titleNode, isNotNull, reason: "Could not find 'title' identifier");
    final nonNullTitleNode = titleNode!;

    // Verify AST structure
    print('Title node type: ${nonNullTitleNode.runtimeType}');
    print('Title parent type: ${nonNullTitleNode.parent.runtimeType}');
    print(
      'Title parent parent type: ${nonNullTitleNode.parent?.parent.runtimeType}',
    );

    expect(
      nonNullTitleNode.parent,
      isA<Label>(),
      reason: "Parent of title identifier should be Label",
    );
    expect(
      nonNullTitleNode.parent?.parent,
      isA<NamedExpression>(),
      reason: "Parent of Label should be NamedExpression",
    );

    // Mock resolution: Set element of 'title' to a ParameterElement
    // We use dynamic to bypass the interface read-only restriction, assuming the underlying implementation allows it.
    // In analyzer AST, setters are often available on the implementation.
    try {
      (titleNode as dynamic).staticElement = _FakeParameterElement();
    } catch (_) {
      // If staticElement setter fails, try element (though staticElement failed before, maybe element works)
      try {
        (titleNode as dynamic).element = _FakeParameterElement();
      } catch (_) {}
    }

    // Verify mock was successful
    var element;
    try {
      element = (titleNode as dynamic).staticElement;
    } catch (_) {}

    if (element == null) {
      try {
        element = (titleNode as dynamic).element;
      } catch (_) {}
    }
    expect(
      element,
      isNotNull,
      reason:
          "Failed to mock element on title node. Test is invalid without resolution mock.",
    );

    // Run the visitor
    final visitor = _UsedVariableVisitor();
    unit.accept(visitor);

    // Verify
    // If bug exists: title is collected
    // If fixed: title is NOT collected
    if (visitor.usedVariables.isNotEmpty) {
      fail('Bug reproduced: "title" was collected as a variable usage.');
    }
  });
}

class _FindTitleVisitor extends RecursiveAstVisitor<void> {
  SimpleIdentifier? titleNode;
  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (node.name == 'title') {
      titleNode = node;
    }
  }
}

class _FakeParameterElement implements FormalParameterElement {
  @override
  String? get name => 'title';

  @override
  Element? get enclosingElement => _FakeConstructorElement();

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// Duplicated visitor from lib/rules/prefer_declarative_over_widget_nesting.dart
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

class _FakeConstructorElement implements ConstructorElement {
  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
