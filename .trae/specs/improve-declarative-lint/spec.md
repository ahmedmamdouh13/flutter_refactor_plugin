# Improve Declarative Lint Rule Spec

## Why
The current implementation relies on a whitelist of "Content" widgets (like `Text`, `Icon`) to flag nesting. This approach fails to catch custom widgets (e.g., `MyHomePage`) and other unlisted widgets. The goal is to generalize the detection logic to flag *all* non-structural widgets in content slots and improve the fix to generate semantically named helper methods based on the parameter context.

## What Changes
- **Generalize Detection Logic (Invert Heuristic)**:
    - Instead of checking if a widget is in a "Content" list, check if it is **NOT** in a "Structural" list (e.g., `Column`, `Row`, `Padding`, `Center`, `SizedBox`, `Expanded`, `Flexible`).
    - Flag **ANY** widget instantiation (including custom widgets) found in a named argument (e.g., `home:`, `child:`, `header:`) or list (e.g., `children:`) unless it is structural.
- **Generalize Fix Naming Strategy**:
    - **Named Arguments**: Use the parameter name as the primary source for the method name (e.g., `header: MyHeader()` -> `_buildHeader`).
    - **List Items**: Use the widget class name (e.g., `children: [MyWidget()]` -> `_buildMyWidget`).
    - **Collision Handling**: Append numbers for duplicates (e.g., `_buildText1`).
- **Generalize Return Type Inference**:
    - Inspect the static type of the parameter the widget is assigned to.
    - If the parameter type is a specific subtype of `Widget` (e.g., `PreferredSizeWidget`, `Sliver`), the extracted method must return that type.
    - Otherwise, default to `Widget`.

## Impact
- Affected specs: `prefer_declarative_over_widget_nesting` rule.
- Affected code: `lib/rules/prefer_declarative_over_widget_nesting.dart`.

## ADDED Requirements
### Requirement: Universal Widget Detection
The system SHALL flag any widget instantiation in a content role unless it is explicitly whitelisted as a "Structural" widget (e.g., Layout widgets).

#### Scenario: Custom Widget in Argument
- **WHEN** user writes `myProp: MyCustomWidget()`
- **THEN** `MyCustomWidget` is flagged for extraction.

### Requirement: Parameter-Based Naming
The fix SHALL derive the method name from the named parameter it is assigned to.

#### Scenario: Arbitrary Parameter
- **WHEN** user writes `topSection: Container(...)`
- **THEN** the extracted method is named `_buildTopSection`.

## MODIFIED Requirements
### Requirement: Return Type Inference
The fix SHALL infer the return type dynamically from the parameter's static type.

#### Scenario: Specific Widget Type
- **WHEN** user writes `appBar: AppBar(...)` (where `appBar` expects `PreferredSizeWidget`)
- **THEN** the extracted method returns `PreferredSizeWidget`.
