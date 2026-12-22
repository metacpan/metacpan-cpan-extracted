package Testophile;

use v5.8;

use FindBin qw( $Bin );

use Cwd                     qw( abs_path );
use File::Basename          qw( dirname );
use File::Spec::Functions   qw( canonpath catdir );

use FindBin::libs qw( base=lib subdir=FindBin subonly );

use Test::More tests => 1;

# canonpath both sides: the module returns abs_path's form, '/' on
# MSWin32, where catdir gives '\'.

my $expect  = canonpath abs_path catdir dirname( $Bin ), qw( lib FindBin );
my $found   = canonpath $INC[0];

is $found, $expect, 'subonly: $INC[0] is lib/FindBin';

__END__
