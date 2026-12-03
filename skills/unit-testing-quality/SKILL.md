---
name: unit-testing-quality
description: Applies consistent quality standards when creating, updating, or reviewing unit tests in any language or test framework. Use for unit-test authoring, refactoring, or review.
---

# Unit Testing Quality

Apply these standards whenever creating, updating, or reviewing unit tests. First inspect the repository's existing test framework, naming conventions, helpers, and documentation style; follow them instead of introducing new dependencies or imposing a specific framework. These standards are framework- and language-agnostic unless a rule below is explicitly scoped to C#.

## Test structure

Organize each test into three clearly identifiable sections:

1. `// Arrange`: prepare dependencies, input data, and initial state.
2. `// Act`: perform one principal action under test.
3. `// Assert`: verify observable results and only the relevant interactions.

Use the language's established comment syntax for the section labels. Keep setup in Arrange, the single behavior invocation in Act, and all verification in Assert. Keep tests short and easy to understand.

## Test names

Name each test using the pattern:

`Action_Scenario_ExpectedOutcome`

The name should identify the operation, relevant condition, and observable result. Use separate, descriptive tests for distinct outcomes; avoid vague names or combining success and failure cases in one test.

## Documentation

Document new test fixtures/classes (all members), lifecycle methods (such as setup and teardown), private test helpers, and each new test when the language and repository conventions support it.

Use documentation comments. Each test's summary should state:

- `Given`: the initial state or precondition.
- `When`: the action performed.
- `Then`: the expected observable outcome.

Note: For C# tests, use XML documentation comments.

## One behavior per test

A test should verify one behavior and one outcome. When outcomes differ (for example, persistence succeeds versus fails), write independent tests with independent setup and state. Do not execute multiple scenarios in one test or share mutable state between those scenarios.

## Assertions and test doubles

- Assert caller-visible outcomes: result types and contents, returned data, preserved input/model values, or observable state changes.
- Prefer assertions that explain what behavior is required; do not assert unnecessary implementation details.
- Use mocks/fakes/stubs according to the project's existing tools. Verify persistence calls or other interactions only when that interaction is part of the required behavior.
- Avoid assertions that merely confirm a test ran or that an object is non-null when stronger outcome assertions are available.

## Execution and reporting

When asked to implement tests, inspect the relevant production behavior and nearby tests first. Run the smallest relevant test selection using the repository's existing runner, and report the exact validation performed. If no test infrastructure or runnable test command exists, state that limitation explicitly; do not claim tests passed based only on source inspection or compilation.
