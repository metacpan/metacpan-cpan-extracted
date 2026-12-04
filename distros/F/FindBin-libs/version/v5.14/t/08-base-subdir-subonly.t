package Testophile;

use v5.8;

use Cwd             qw( abs_path );
use File::Temp      qw( tempdir );

use Test::More tests => 2;

# the search starts from Bin=, not from t/, so the fixture lives in
# a private tempdir (tmpfs where TMPDIR is one): nothing is written
# to the tree, parallel tests cannot collide, and tempdir removes it,
# and the foo under it, at exit.

my $tmp_d   = tempdir CLEANUP => 1;

mkdir "$tmp_d/base"
or die "Cannot create '$tmp_d/base': $!\n";

mkdir "$tmp_d/base/foo", 0555
or die "Cannot create '$tmp_d/base/foo': $!\n";

require FindBin::libs;

FindBin::libs->import( "Bin=$tmp_d", qw( base=base subdir=foo subonly ) );

# abs_path gives the same form of the path as the module, whatever
# the slashes or symlinks in TMPDIR.

for my $expect ( abs_path "$tmp_d/base/foo" )
{
    is $INC[0], $expect, "Found only foo subdir ($INC[0])";
}

FindBin::libs->import;

for my $expect ( qr{ \W lib $ }x )
{
    like $INC[0], $expect, "Added lib dir ($INC[0])";
}

__END__
