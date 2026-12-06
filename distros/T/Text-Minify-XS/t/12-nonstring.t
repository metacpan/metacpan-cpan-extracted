use v5.14;
use warnings;

use Test2::V0;

use Tie::Scalar;

use Text::Minify::XS qw( minify minify_ascii );

# A defined scalar that holds no string (an integer, a float, a reference, a
# decoded-JSON boolean, a tied value) must be stringified like any other Perl
# string argument, not read through its PV slot.

my $iv = 40 + 2;
is minify($iv),       "42", 'integer is stringified';
is minify_ascii($iv), "42", 'integer is stringified (ascii)';

my $nv = 1 + 0.5;
is minify($nv),       "1.5", 'float is stringified';
is minify_ascii($nv), "1.5", 'float is stringified (ascii)';

my $ref = [];
is minify($ref),       "$ref", 'reference is stringified';
is minify_ascii($ref), "$ref", 'reference is stringified (ascii)';

is minify("  text  \n"), "text\n", 'string unchanged';
is minify(undef), undef, 'undef unchanged';

tie my $tied, 'Tie::StdScalar';
$tied = "  tied  \n";
is minify($tied),       "tied\n", 'tied scalar is fetched';
is minify_ascii($tied), "tied\n", 'tied scalar is fetched (ascii)';

done_testing;
