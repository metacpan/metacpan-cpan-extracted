# Allocated core validation specification

This is an implementation specification for UNC-1, not a change to PLAN.md.
Derivatives refer to original independent inputs; their standard deviations travel
alongside the sorted derivative list. Zero derivatives are discarded. Clones share
input identities; separate constructors do not. Undefined derivatives propagate NaN.

Covariance input symmetry and Cholesky residual checks use tolerance 1e-12 times
the largest absolute matrix entry. This matrix-relative convention also applies to
round-trip tests, including entries whose expected covariance is zero. Empty and
singular positive semidefinite matrices are valid; nonfinite matrices are invalid.

Analytic and quadratic-form comparisons use relative tolerance 1e-12 with an
absolute floor of 1e-12, except scaled-matrix round trips, whose absolute tolerance
is 1e-12 times the matrix scale. Central finite differences use a step of 1e-5
and relative tolerance 1e-8 with absolute floor 1e-8. These looser bounds account
for subtraction error in an independent binary64 numerical differentiation route.
Tests contain no oracle fixtures; fixture production belongs to UNC-2.

Behavior checks in tests/core.rs:
- Given shared inputs, when subtracting or dividing the same value, then the
  uncertainty cancels (identities_and_input_derivatives).
- Given independent inputs, when arithmetic and reference/assignment overloads
  are used, then nominal values and uncertainties agree with analytic formulas
  and independent numerical derivatives (operator_forms and numerical_route).
- Given a covariance matrix, when constructing correlated values, then the
  covariance round trip agrees, including singular matrices; invalid inputs
  return an error (matrix_cases and invalid_inputs).
- Given 1,000 deterministic coefficient sets, when forming a linear combination,
  then its variance agrees with the independently evaluated quadratic form
  (deterministic_quadratic_forms).
- Given alloc without std, when the same integration tests run, then the core
  behavior is unchanged. Without alloc the README example is feature gated.
