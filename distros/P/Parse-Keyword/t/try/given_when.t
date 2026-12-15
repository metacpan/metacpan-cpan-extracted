use strict;
use warnings;
use Test::More;
use lib 't/try/lib';
use 5.014;

no if $] >= 5.017011, warnings => 'experimental::smartmatch';
no if $] >= 5.037011, warnings => 'deprecated::smartmatch';

use Try;

my ( $error, $topic );

given ("foo") {
    when (qr/./) {
        try {
            die "blah\n";
        } catch {
            $topic = $_;
            $error = $_[0];
        }
        pass("syntax ok");
    };
}

is( $error, "blah\n", "error caught" );

{
    local $TODO = "perhaps a workaround can be found"
        if $] < 5.018;
    is( $topic, $error, 'error is also in $_' );
}

done_testing;
