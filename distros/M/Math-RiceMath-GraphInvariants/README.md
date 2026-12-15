# Math::RiceMath::GraphInvariants

This pure-Perl module calculates graph polynomials, counts, distances, and spectra.
It works with simple undirected graphs of at most 32 vertices.
It needs no runtime module outside the Perl core.

Install with:

```sh
cpanm Math::RiceMath::GraphInvariants
```

Calculate a path diameter and spanning tree count:

```perl
use strict;
use warnings;
use Math::RiceMath::GraphInvariants qw(diameter spanning_tree_count);
use Math::RiceMath::GraphInvariants::Graph ();

my $graph = Math::RiceMath::GraphInvariants::Graph->path(4);
print diameter($graph), " edges\n";
print spanning_tree_count($graph), " spanning tree\n";
```

Read the [full documentation](https://github.com/ricemath/ricemath-graph-invariants/blob/HEAD/docs/perl.md).

To test an unpacked distribution, install Test2::V0 first.
Then run `perl Makefile.PL` and `make test`.
The tests need no network access.

Copyright (c) 2026 Kevin J. Rice.
Use this module under the MIT licence or the Apache Licence 2.0.
The combined licence text and notices are in `LICENSE`.
