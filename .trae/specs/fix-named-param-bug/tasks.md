# Tasks

- [x] Task 1: Create a reproduction test case
  - [x] Create `test/repro_named_param_bug.dart` that mimics the failing scenario (e.g. extracting `MyHomePage(title: '...')`).
  - [x] Run the visitor logic on this test case and verify it incorrectly identifies `title` as a variable.
- [x] Task 2: Fix `_UsedVariableVisitor` logic
  - [x] Investigate why `visitNamedExpression` override or `parent is Label` check is failing.
  - [x] Implement robust check (e.g. verify `node.staticElement` is not a `ParameterElement` of a called function if `node` is a label).
  - [x] Ensure `visitNamedExpression` is actually preventing recursive visit.
- [x] Task 3: Verify the fix
  - [x] Run the repro test case again and confirm `title` is no longer detected.
  - [x] Verify other scenarios (e.g. usage of actual variables) still work correctly.

# Task Dependencies
- Task 2 depends on Task 1.
- Task 3 depends on Task 2.
