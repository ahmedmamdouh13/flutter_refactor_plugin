# Tasks

- [x] Task 1: Run lint fix on example
  - [x] Execute `dart run custom_lint --fix` in the `example` directory.
  - [x] Capture the diff or file changes to review what happened.
- [x] Task 2: Verify changes in `example/lib`
  - [x] Check if `main.dart` and other files were refactored correctly.
  - [x] Verify that parameters are passed correctly (no missing variables, no extra labels).
  - [x] Verify that `RichText` and other structural widgets handled correctly.
- [x] Task 3: Refine lint rule
  - [x] Modify `prefer_declarative_over_widget_nesting.dart` to:
    - [x] Check if the node is a `Widget` (or `InlineSpan`) before flagging.
    - [x] Exclude `EdgeInsets`, `BoxDecoration`, `Color`, etc.
  - [ ] Re-run fix on example to verify fewer false positives.

# Task Dependencies
- Task 2 depends on Task 1.
- Task 3 depends on Task 2 (conditional).
