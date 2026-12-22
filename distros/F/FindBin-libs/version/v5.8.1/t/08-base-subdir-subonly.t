package Testophile;

use v5.8;

use Cwd                     qw( abs_path );
use File::Spec::Functions   qw( canonpath catdir );
use File::Temp              qw( tempdir );

use Test::More tests => 2;

# the search starts from Bin=, not from t/, so the fixture lives in
# a private tempdir (tmpfs where TMPDIR is one): nothing is written
# to the tree, parallel tests cannot collide, and tempdir removes it,
# and the foo under it, at exit.

# abs_path: TMPDIR may itself be behind a symlink (/var ->
# /private/var on darwin), which the module does not resolve in Bin=.

my $tmp_d   = abs_path tempdir CLEANUP => 1;
my $base_d  = catdir $tmp_d,  'base';
my $foo_d   = catdir $base_d, 'foo';

mkdir $base_d
or die "Cannot create '$base_d': $!\n";

mkdir $foo_d, 0555
or die "Cannot create '$foo_d': $!\n";

require FindBin::libs;

FindBin::libs->import( "Bin=$tmp_d", qw( base=base subdir=foo subonly ) );

# canonpath both sides: abs_path gives '/' on MSWin32, catdir '\'.

for my $expect ( canonpath abs_path $foo_d )
{
    is canonpath( $INC[0] ), $expect, "Found only foo subdir ($INC[0])";
}

FindBin::libs->import;

for my $expect ( qr{ \W lib $ }x )
{
    like $INC[0], $expect, "Added lib dir ($INC[0])";
}

__END__
