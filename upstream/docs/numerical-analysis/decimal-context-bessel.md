# Bessel J and Y decimal contexts

## Scope and result

This audit covers the public real Bessel J and Y entries, their real-to-complex continuation for a negative argument, and the shared series, recurrence,
Hankel, and Debye calculations in `bessel.c`. The entries do not accept matrix operands. Long and short integer behaviour is outside this audit.

Both public entries retain `ctxtReal75`. The alternating power series used through the order and argument transition can lose almost 39 decimal places.
A p51 candidate therefore has too little precision even for several existing cases. P75 is the narrowest established project context for the current
algorithm. A future p51 implementation would need a different calculation in the transition region, such as a backward recurrence with a proved
normalisation error or a uniform asymptotic expansion.

| Route | Working context | Reason |
| --- | --- | --- |
| J power series | 75 | Alternating terms can exceed the result by nearly `1e39` in the selected region |
| Temme's series for Y of two orders near zero | 75 | Alternating terms can exceed the result by nearly `1e26` below argument 60 |
| Large-argument Hankel expansion | 75 | The two asymptotic sums and final phase can cancel near a zero |
| Large-order Debye expansion and recurrence | 75 | Polynomial sums, phase evaluation, and recurrence conditioning vary across the turning region |
| Negative-argument continuation | 75 | Uses the p75 magnitude and retains the phase and the additional J term for Y |
| Final decimal128 value | 34 | The selected calculator rounding mode is applied only at conversion |

Differences confined to the accepted p39-to-p34 conversion boundary are outside this analysis.

## Power-series cancellation

For integer order `n`, the J series has terms

```text
t[k] = (x/2)^(2k+n) / (k! (k+n)!)
J[n](x) = sum((-1)^k t[k], k >= 0).
```

Its summation condition is

```text
kappa = sum(abs(t[k])) / abs(J[n](x)).
```

At `n = 3`, `x = 90`, independently evaluated terms give

```text
max(t[k])                  = 4.11336608e36, at k = 43
sum(abs(t[k]))             = 4.88724374e37
abs(J[3](90))              = 8.103026409631476143...e-2
log10(kappa)               = 38.780416744185866...
```

Thus a p51 calculation has only about 12 decimal places after cancellation, before allowing for term generation and accumulation. The measured p51
value of J at this point agrees for 13 significant digits. Integer-order Y combines J with a finite factorial sum, a logarithmic term, and a second
alternating series. At order 3 and argument 90, the p51 Y value agrees for only 11 significant digits.

The transition examples at order 90 are also unsuitable for p51. At order 90 and argument 112.5, the J-series condition consumes about 33.56 decimal
places; the p51 candidate retains 18 significant digits. These losses explain all seven failures in the 126-case p51 experiment:

```text
J(3, 89.99), J(3, 90), J(90, 112.5)
Y(3, 89.99), Y(3, 90), Y(90.01, 90), Y(90, 112.5)
```

P39 and p34 cannot improve on p51 for this arithmetic graph. The p34 exponent range also permits premature range loss in intermediate powers even
when the final value is finite. P75 leaves about 36 decimal places after the largest measured cancellation before accumulation error. Exact
subtraction and scaling confirm the selected 34-digit J and Y values at `(n,x)=(3,90)` in every rounding mode.

This does not establish correct rounding for every decimal128 input. The relative condition is unbounded arbitrarily close to a zero, and the
asymptotic expansions have input-dependent truncation error. It establishes p75 as the narrowest available width that resolves the identified finite
cases with the current region selection.

The p51 figures for Y above were measured with an earlier series for integer orders.

## Selection of the method

| Order | Argument | J | Y |
| --- | --- | --- | --- |
| below 1000, and negative | below 60 | power series | Temme's series and the recurrence |
| below 1000, and negative | 60 to 100 | power series below 90, and below 100 where Hankel's expansion does not apply | Hankel's expansion, or the recurrence |
| below 1000, and negative | from 100 | Hankel's expansion, or the recurrence | Hankel's expansion, or the recurrence |
| from 1000 | outside 0.75 to 1.25 times the order | Debye's expansions | Debye's expansions |
| from 1000 | from 0.75 to 1.25 times the order | recurrence | recurrence |

Hankel's expansion applies directly to orders between -200 and 200 where the argument is above 1.25 times the magnitude of the order. At argument 60 and
order 48 its smallest term is about `1e-45`. At order 200 and argument 250 its terms grow to about `1e32` before they shrink, which leaves 42 digits.

The recurrence starts from the two orders `mu` and `mu + 1`, where `n - mu` is an integer and `abs(mu) <= 1/2`. Below argument 60 their values come from the
series of N. M. Temme, J. Comput. Phys. 21 (1976) 343, and from Hankel's expansion above it. The series has no division by `sin(mu*pi)`, so an order near an
integer loses no digits. At argument 60 its terms cancel to about 26 digits, and the smallest term of Hankel's expansion is about `exp(-120) = 1e-52`.

The upward recurrence is stable for Y. It is stable for J only up to an order equal to the argument. For a larger order the identity

```text
J[n+1](x)*Y[n](x) - J[n](x)*Y[n+1](x) = 2/(pi*x)
```

gives J from the same recurrence for Y:

```text
J[n](x) = -2/(pi*x) * Y[n](x) * sum(1/(Y[k](x)*Y[k+1](x)), k = n, n+1, ...).
```

Every Y in the sum is negative, so the terms have one sign and none of them cancel.

A negative order that is not an integer uses

```text
J[-n](x) = cos(n*pi)*J[n](x) - sin(n*pi)*Y[n](x)
Y[-n](x) = sin(n*pi)*J[n](x) + cos(n*pi)*Y[n](x).
```

At argument zero, J is 0 and Y is `-Infinity` for a positive order, and the same two identities give the value and the sign for `-n`. Y of a negative
half-integer order is 0 there, since its cosine is 0. Y of order `-Infinity` has no limit and is NaN.

Against mpmath, 4584 points with orders from -900 to 900 and arguments from `1e-886` to 1346 agree as follows before the rounding to 34 digits: Y to at
least 42 digits, J from argument 90 to at least 42 digits, and J below argument 90, where the power series is unchanged, to at least 34 digits.

## Other regions

For sufficiently large argument relative to order, the Hankel expansion accumulates separate even and odd sums and stops when a term leaves its sum
unchanged at 75 digits, or at the smallest term. The final sine-cosine combination can cancel near a Bessel zero, so a component-relative result cannot have a uniform bound.
The high-precision angle-reduction and trigonometric helpers retain the p75 request.

For orders from 1000 the code selects a hyperbolic Debye expansion below `0.75*order`, a trigonometric Debye expansion above `1.25*order`, and the
recurrence between them. The sums of the Debye polynomials stop when a term leaves its sum unchanged at 75 digits. At order 1000 the smallest term is
about `1e-116` at `0.75*order` and `1e-92` at `1.25*order`. With `U[k](t) = sum(c[k,j]*t^(k+2j), j = 0..k)` and `m = 2(k+2j) + 1`, the derivative and the
integral of the recurrence for the polynomials give one factor for each coefficient:

```text
c[k+1,j] = m*(m*c[k,j] - (m-4)*c[k,j-1]) / (4*(m+1)).
```

This form agrees exactly, in rational arithmetic, with the recurrence of Abramowitz and Stegun, 9.3.10, for the first 100 polynomials. The exponential, logarithmic,
trigonometric, Gamma, and complex product helpers are separately audited dependencies. The present evidence supports faithful 34-digit results on the
file-driven transition and exponent-range cases, not a uniform relative-error theorem through every recurrence or every zero.

## Integer-order and special-value repairs

For an integer `n`, the exact identities are

```text
J[-n](x) = (-1)^n J[n](x)
Y[-n](x) = (-1)^n Y[n](x).
```

The former J code replaced every negative integer order by its magnitude and omitted the parity sign. The former Y code applied the sign only in its
small-order series, not in the large-order routes. The revised helpers obtain the exact remainder modulo two in the supplied wide context, calculate
with the positive order, and apply the sign once to the completed value. This also gives `Y[-3](0) = +Infinity` from the positive-axis limit.

For finite order, both J and Y tend to zero as a positive real argument tends to positive infinity. The revised helpers return zero before starting an
asymptotic calculation. NaN inputs still propagate, and infinite order remains outside the finite-order algorithms.

## Verification

The final file-driven Bessel set contains 176 checks. The former source succeeds in 170; its six failures comprise two negative odd-order J values, one
large negative odd-order Y value, `Y[-3](0)`, and the two positive-infinite-argument limits. The revised source succeeds in all 176.

A clean repository test run succeeds for all 16,056 checks, with no GMP allocation left active. Compilation emits no diagnostic from the changed
source; the existing macOS linker section-alignment message remains.

Reference values for the integer-order cases were evaluated independently at 2048-bit precision. Added checks include orders -3 and -101, the zero
and infinity limits, and exact 34-digit residual checks for J(3,90) and Y(3,90) under all seven calculator rounding modes. All additions use the
existing file-driven test program.
