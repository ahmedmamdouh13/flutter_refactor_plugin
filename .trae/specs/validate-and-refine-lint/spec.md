# Validate and Refine Lint Spec

## Why
The user wants to verify that the `custom_lint` fixes work correctly on the example project (`example/lib`) and ensure the resulting code follows single-responsibility and declarative principles. This is a crucial validation step for the plugin.

## What Changes
- Run `dart run custom_lint --fix` in `example/`.
- Review the changes in `example/lib` to ensure they make sense (no logic breakage, correct parameter passing, meaningful method names).
- If deficiencies are found in the lint rule (e.g., bad names, missed variables, over-extraction), modify `lib/rules/prefer_declarative_over_widget_nesting.dart` to improve it.

## Impact
- **Affected specs**: None.
- **Affected code**: 
    - `example/lib/**/*.dart` (will be modified by the fix).
    - `lib/rules/prefer_declarative_over_widget_nesting.dart` (might be improved).

## ADDED Requirements
### Requirement: Apply Fixes
The system SHALL apply available auto-fixes to the example project.

### Requirement: Verify Fix Quality
The applied fixes SHALL:
- Extract widgets into helper methods correctly.
- Pass necessary parameters (and only necessary ones).
- Maintain the original behavior of the app.

### Requirement: Refine Rule (Optional)
If the fixes are suboptimal, the rule logic SHALL be updated to produce better results (e.g., better naming, better scope detection).
