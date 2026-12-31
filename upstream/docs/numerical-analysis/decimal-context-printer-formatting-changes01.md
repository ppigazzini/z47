# Decimal contexts for printer number formatting, changes 01

This note records what has changed in `printing/print.c` since `decimal-context-printer-formatting.md` was written. That note is not changed. Where the two
differ, this note describes the code.

## Polar complex numbers

In the note, the magnitude and the angle of a polar complex number are computed at 18 digits in every format. Two cases now use 39 digits and round the result to
32 digits.

| Route                                                                            | Work precision | Digits kept | Reason                                                                        |
|----------------------------------------------------------------------------------|---------------:|------------:|-------------------------------------------------------------------------------|
| `FIX`, `SCI`, `ENG` and `SIG` with fewer than 14 digits set                      |      18 digits |          18 | As in the note                                                                |
| The same, within 100 units of the last of the 18 digits from a rounding boundary |      39 digits |          32 | The 18 digit value can be on the other side of the boundary                   |
| `ALL`, and every format with 14 or more digits set                               |      39 digits |          32 | `ALL` prints the error of the last computed digit as zeros or as wrong digits |

The note calls a 34, 39, 51 or 75 digit coefficient unnecessary at the 16 figure output. That applies to the first row only.

**Why the 18 digits are not enough in `ALL`.** `ALL` prints every digit up to 16 and, with `TRL0` set, trailing zeros where the number has more digits than
are printed. The last of the 18 computed digits has an error, and it was printed: 5.42 entered at 75 grad printed as `5.42∡75.00000000000000`.

**Why a rounding boundary needs 39 digits.** The two guard digits were part of the number that is rounded for the paper, so their error decided the result
at a boundary. 5.42 entered at 63.15 grad printed as `5.4∡63.1` in `FIX 1`, and 63.15 prints as 63.2.

**Why 39, and why 32 are kept.** The real and imaginary parts are stored with 34 digits and no guard digits. Their rounding is a relative error of at most
`1E-33` in the magnitude and in the angle, which more computed digits cannot remove. It is less than half a unit of digit 32, so the value rounded to 32
digits is the entered number where that has 32 digits or fewer. The conversion of the angle from radians loses 2 to 3 of the 39 digits, which leaves at
least 36. Above 39 digits the arctangent is a series at 75 digits, which takes over four times as long on the R47
(`tools/debug-sessions/PolarDigits/2026-12-29/testLog.md`).

## Rounding modes

| Step                                        | Mode             |
|---------------------------------------------|------------------|
| The computation at 18 or 39 digits          | half even, fixed |
| From 39 to 32 digits                        | RM               |
| From 18 or 32 digits to the digits on paper | DRM              |

The value of 32 digits fits in a Real34, so packing it changes no digit. With RM set to a directed mode the value gains or loses a unit in digit 32, as
every result does under that mode, and `ALL` prints it with zeros or with nines.

## Verification

`polar_display_cov.txt` covers an entered number in `ALL` with `TRL0` set and clear, a number with 22 digits, values at a rounding boundary in `FIX` and `SIG`,
and the step to 32 digits under RM away from zero. The expected text is the entered number, or the magnitude and the angle of the stored parts computed
independently at 60 digits.

## Numbers longer than the paper field

In the note, a number is formatted once with 16 significant figures, and `_realStringToPrint` then shortens the text to the field. A text that is shortened is
truncated: its last printed digit is not rounded, and the unit of an angle is lost.

A number longer than its field is now formatted again with fewer digits until it fits. It is formatted from the stored value each time, so the printed
digits are that value rounded once, by DRM.

| Field                              | Characters |
|------------------------------------|-----------:|
| A real, and each part of a complex |         17 |
| A polar angle with its unit        |         18 |
| A real in Print xy                 |         11 |

- In `ALL` the width given to the formatter is reduced by half a digit at a time.
- In `FIX`, `SCI`, `ENG` and `SIG` the number of digits set is reduced by one at a time.
- In `FIX`, a number whose integer part is longer than the field is formatted in `SCI`.

`-50.46007012200895424721722606342087` printed as `-50.4600701220089` and now prints as `-50.4600701220090`. In `FIX 2`, Print xy printed
`9260404952723.85` as `92604049527` and now prints `9.26040E12`.

`polar_display_cov.txt` covers a real, a real in the field of Print xy, a rectangular complex and two polar complex numbers. The expected digits are the
decimal rounding of the stored value, or of the magnitude and the angle computed independently at 60 digits.
