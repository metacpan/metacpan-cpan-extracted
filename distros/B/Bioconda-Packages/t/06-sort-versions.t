use strict;
use warnings;
use Test::More;
use Bioconda::Packages::Updater;

# _sort_versions is the numeric-aware ordering used for recipe_versions and
# published_versions. It is pure (no I/O), so it is cheap to exercise hard.
my $sort = \&Bioconda::Packages::Updater::_sort_versions;

# --- numeric components sort as numbers, not strings ----------------------
is_deeply([ $sort->('1.9', '1.10', '1.2', '1.100') ],
          [qw(1.2 1.9 1.10 1.100)],
          '1.10 sorts after 1.9 (numeric, not lexical)');

is_deeply([ $sort->('0.1.18', '1.25', '1.2', '1.9', '1.10') ],
          [qw(0.1.18 1.2 1.9 1.10 1.25)],
          'realistic mixed-length version set');

# --- separators are normalised (., -, _ all split components) -------------
is_deeply([ $sort->('2.0-1', '2.0-2', '2.0-10') ],
          [qw(2.0-1 2.0-2 2.0-10)],
          'dash-separated build components sort numerically');

is_deeply([ $sort->('1_0_1', '1_0_9', '1_0_10') ],
          [qw(1_0_1 1_0_9 1_0_10)],
          'underscore-separated components sort numerically');

# --- non-numeric components (rc/alpha) fall back to string compare --------
is_deeply([ $sort->('1.0', '1.0.1', '1.0rc1') ],
          [qw(1.0 1.0.1 1.0rc1)],
          'numeric component sorts before a non-numeric one at the same slot');

# --- degenerate inputs ----------------------------------------------------
is_deeply([ $sort->('1.26') ], ['1.26'], 'single element unchanged');
is_deeply([ $sort->() ], [], 'empty input gives empty list');

# --- idempotent: sorting an already-sorted list is a no-op ----------------
my @once  = $sort->('1.2', '1.10', '0.9');
my @twice = $sort->(@once);
is_deeply(\@twice, \@once, 'sort is idempotent');

done_testing;
