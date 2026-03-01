# Fix Named Parameter Detection Bug Spec

## Why
Users reported that the "Extract Widget" refactoring incorrectly identifies named argument labels (e.g., `title` in `title: '...'`) as variables that need to be passed to the extracted method. This results in incorrect method signatures like `_buildHome(title)` when `title` is just a label.

## What Changes
- Modify `_UsedVariableVisitor` in `lib/rules/prefer_declarative_over_widget_nesting.dart`.
- Ensure that `SimpleIdentifier` nodes that act as labels for named arguments are strictly ignored.
- Verify that `visitNamedExpression` override correctly prevents visiting labels.
- Add additional checks if necessary (e.g., checking `node.parent` or `element` properties).

## Impact
- **Affected specs**: None directly.
- **Affected code**: `lib/rules/prefer_declarative_over_widget_nesting.dart`.
- **User Experience**: The refactoring will produce cleaner, correct code without unnecessary parameters.

## ADDED Requirements
### Requirement: Correct Variable Detection
The system SHALL NOT identify named argument labels as used variables.

#### Scenario: Named Argument
- **WHEN** extracting a widget with named arguments (e.g., `MyWidget(param: value)`)
- **THEN** the generated helper method signature SHALL NOT include `param` as an argument unless `value` itself uses a variable named `param`.
