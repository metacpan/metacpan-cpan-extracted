package Testophile;

use v5.8;

use File::Spec::Functions   qw( catpath         );
use Symbol                  qw( qualify_to_ref  );

use Test::More tests => 3;

# each test has its own directories: with HARNESS_OPTIONS=j<n> the
# tests run in parallel, and one removing a shared directory in its
# END broke another still using it.

BEGIN
{
    mkdir './foo_11';
    mkdir './foo_11/etc';
    mkdir './bar_11';
    mkdir './bar_11/etc';
}

END
{
    rmdir './foo_11/etc';
    rmdir './foo_11';
    rmdir './bar_11/etc';
    rmdir './bar_11';
}

require_ok FindBin::libs;

FindBin::libs->import
(
    qw
    (
        base=foo_11
        subdir=etc
        subonly
        export=etc
        noappend
    )
);

note 'First pass has only foo_11/etc:', explain \@etc;

ok 1 == @etc,   'Found one item in @etc';


FindBin::libs->import
(
    qw
    (
        base=bar_11
        subdir=etc
        subonly
        export=etc
        noappend
    )
);

note 'Second pass hash only bar_11/etc:', explain \@etc;

ok 1 == @etc, 'Found two items in @etc';

__END__
