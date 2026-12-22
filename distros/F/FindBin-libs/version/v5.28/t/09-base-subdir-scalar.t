package Testophile;

use v5.8;

use File::Spec::Functions   qw( canonpath catdir );
use Symbol                  qw( qualify_to_ref  );

use Test::More tests => 2;

BEGIN   { mkdir './blib/blort', 0555  }
END     { rmdir './blib/blort'        }

require FindBin::libs;

SKIP:
{
    2.0 < FindBin::libs->VERSION
    or skip "Test for new version", 2;

    FindBin::libs->import
    (
        qw
        (
            base=blib
            subdir=blort
            subonly
            export=snark
            scalar
        )
    );

    my $ref     = qualify_to_ref 'snark';
    my $expect  = catdir qw( blib blort );

    my $value   = ${ *$ref };

    ok $value, "Exported scalar '\$snark'";

    # canonpath: the module returns abs_path's form, '/' on MSWin32,
    # where catdir gives '\'.

    like canonpath( $value ), qr{ \Q$expect\E \z }x, "Found 'blib/blort' ($value)";

}

__END__
