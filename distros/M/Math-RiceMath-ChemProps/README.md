# Math::RiceMath::ChemProps

This Perl module calculates the properties of one pure chemical.
Examples are vapor pressure, heat capacity, liquid volume and transport properties.
You give the coefficients of the chemical. The module holds no property data.

The module binds the C library of ricemath-chem-props with FFI::Platypus.
Download a prebuilt C archive from https://github.com/ricemath/ricemath-chem-props/releases.

## Install

```sh
cpanm Math::RiceMath::ChemProps
```

Set `RICEMATH_CHEM_PROPS_LIB` to the path of the C library.
The file is `libricemath_chem_props_capi.so` on Linux, `libricemath_chem_props_capi.dylib` on macOS and `ricemath_chem_props_capi.dll` on Windows.

## Example

```perl
use strict;
use warnings;
use Math::RiceMath::ChemProps qw(antoine_pressure);

my $pressure = antoine_pressure( 10.0, 1500.0, 230.0, 350.0 );
print "pressure: $pressure\n";
```

The numbers above are invented inputs.
See https://github.com/ricemath/ricemath-chem-props/blob/HEAD/docs/perl.md for every function.
