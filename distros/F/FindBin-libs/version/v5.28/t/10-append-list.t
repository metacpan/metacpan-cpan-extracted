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
    mkdir './foo_10';
    mkdir './foo_10/etc';
    mkdir './bar_10';
    mkdir './bar_10/etc';
}

END
{
    rmdir './foo_10/etc';
    rmdir './foo_10';
    rmdir './bar_10/etc';
    rmdir './bar_10';
}

SKIP:
{
    2.0 < FindBin::libs->VERSION
    or skip "Test for new version", 3;

    require_ok FindBin::libs;

    FindBin::libs->import
    (
        qw
        (
            base=foo_10
            subdir=etc
            subonly
            export=etc
            append
        )
    );


    note 'First pass looks for foo_10/etc:', explain \@etc;

    ok 1 == @etc,   'Found one item in @etc';


    FindBin::libs->import
    (
        qw
        (
            base=bar_10
            subdir=etc
            subonly
            export=etc
            append
        )
    );

    note 'Second pass looks for bar_10/etc:', explain \@etc;

    ok 2 == @etc, 'Found two items in @etc';
}

__END__
