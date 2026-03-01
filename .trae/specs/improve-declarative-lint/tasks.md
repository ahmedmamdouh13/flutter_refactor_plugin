# Tasks

- [ ] Task 1: Refactor `_WidgetVisitor` for Generalized Detection
  - [ ] SubTask 1.1: Replace "Content Widget" whitelist with "Structural Widget" blacklist (e.g., `Column`, `Row`, `Stack`, `Padding`, `Center`, `Align`, `SizedBox`, `Expanded`, `Flexible`).
  - [ ] SubTask 1.2: Implement logic to flag *any* widget instantiation that is not structural when it appears in a `NamedExpression` or `ListLiteral`.
  - [ ] SubTask 1.3: Ensure `child` arguments of structural widgets are *not* flagged (e.g., `Center(child: Text(...))` -> `Text` should be flagged, but `Center` itself should not be flagged if it's inside another layout). Wait, if `Center` is inside `Column`, `Center` is structural so it's allowed. `Text` inside `Center` is content so it's flagged.
- [ ] Task 2: Implement Generalized Parameter-Based Naming in `_ExtractWidgetMethodFix`
  - [ ] SubTask 2.1: Logic to extract parameter name from `NamedExpression` parent.
  - [ ] SubTask 2.2: Logic to generate `_build${ParameterName}`.
  - [ ] SubTask 2.3: Logic to fallback to `_build${WidgetName}` for list items.
  - [ ] SubTask 2.4: Implement name collision resolution (incrementing suffix).
- [ ] Task 3: Implement Generalized Return Type Inference
  - [ ] SubTask 3.1: Access the `staticParameterElement` of the `NamedExpression` or the element type of the `ListLiteral`.
  - [ ] SubTask 3.2: Determine the return type string (e.g., `PreferredSizeWidget`, `Widget`).
  - [ ] SubTask 3.3: Handle nullable types correctly.
