# Monte Carlo mode

Feature `mc` (turns on `alloc`). `monte_carlo(inputs, f, samples, seed)` draws the
inputs as a multivariate normal distribution, evaluates `f` at each draw, and
returns an `McResult`: the sample mean, the sample standard deviation (divisor
`samples - 1`), and the 2.5 % and 97.5 % quantiles. This is the propagation of
distributions of JCGM 101 (source: JCGM 101:2008, locator: missing, read: via the
project plan). `McResult::agrees_with(&linear, rel_tol)` tells whether the linear
standard deviation is within `rel_tol` of the Monte Carlo one.

## When to use it

The linear method (the rest of the crate) is exact only for a linear function.
Use the Monte Carlo mode to check a linear result where the function is not
linear over the width of the input distributions: large relative uncertainties,
exponentials, powers, divisions by a value near zero, a function near an extremum.
If `agrees_with` is false at your tolerance, report the Monte Carlo result or
reduce the input uncertainties. The mode checks only the normal-input case: each
input is normal with its nominal value as mean, and the inputs have the covariance
matrix of the linear values (correlations kept).

## How it samples

- Generator: xoshiro256** seeded by splitmix64 from `seed`, in the crate, with no
  dependency. Uniforms are `(k + 1) / 2^53` for the top 53 bits `k`, in (0, 1].
- Normals: Box-Muller through `libm` (`src/math.rs`), both values of each pair used.
- Correlation: the Cholesky factor of the covariance matrix (the factorization of
  `correlated_values`, same tolerances).
- Quantiles: the sorted sample of rank `ceil(p * samples)` for p = 0.025 and 0.975.
- The same seed gives bit-identical results on every platform (all math through
  `libm`, fixed operation order). A covariance matrix that cannot be factored, or
  zero samples, gives NaN fields.

## Test settings and measured numbers

Tests in `tests/mc.rs` read these values: agreement tolerance 0.02,
linear sample count 200000, exp sample count 200000, seed value `20261129`.

Linear function `3a - 2b + 0.5c + 1` with `a = 2 ± 0.3` and `b, c` correlated
(variances 0.04 and 0.09, covariance 0.012):

| Quantity | Value |
|---|---|
| linear std dev | 0.984124 |
| Monte Carlo std dev | 0.983223 |
| ratio MC / linear | 0.9991 |
| Monte Carlo mean (nominal 4.75) | 4.749244 |
| 2.5 % and 97.5 % quantiles | 2.819515 and 6.673627 |

`exp(x)` with `x = 1 ± 0.5` (relative std dev 50 %); the closed form of the
log-normal distribution gives mean `exp(1.125)` and std dev
`exp(1.125) * sqrt(expm1(0.25))`:

| Quantity | Value |
|---|---|
| linear std dev `exp(1) * 0.5` | 1.359141 |
| Monte Carlo std dev | 1.648890 |
| closed-form std dev | 1.641572 |
| ratio MC / linear | 1.2132 |
| Monte Carlo mean (closed form 3.080217) | 3.085339 |
| 2.5 % and 97.5 % quantiles | 1.019917 and 7.277500 |

The linear method underestimates the standard deviation of `exp(x)` here by
17.6 %, so `agrees_with(&linear, 0.02)` is false. Test times: each test of `tests/mc.rs` finished in 0.31 s or less in debug and 0.04 s or less in release (measured on a shared, loaded build host).
