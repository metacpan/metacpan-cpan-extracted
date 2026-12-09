use strict;
use warnings;
use Config;
use Test::More;
use Uniform::HTMX;

my @headers = (
    [ 'is_htmx',            'HX-Request' ],
    [ 'is_boosted',         'HX-Boosted' ],
    [ 'is_history_restore', 'HX-History-Restore-Request' ],
);

my @cases = (
    [ undef,              0, 'undefined' ],
    [ '',                 0, 'empty' ],
    [ 'true',             1, 'true' ],
    [ 'TrUe',             1, 'mixed case' ],
    [ " \tTRUE\t ",       1, 'space and tab padding' ],
    [ "\r\ntrue\r\n",     1, 'legacy whitespace handling' ],
    [ "\x{2003}true\x{2003}", 1, 'Unicode whitespace' ],
    [ 'false',            0, 'false' ],
    [ '1',                0, 'number' ],
    [ " \t ",            0, 'whitespace only' ],
    [ 'truex',            0, 'extra characters' ],
    [ 'tr ue',            0, 'interior whitespace' ],
    [ "true\nfalse",      0, 'extra line' ],
);

for my $header (@headers) {
    my ($method, $name) = @$header;
    my $missing = Uniform::HTMX->new(in => {});
    is($missing->$method(), 0, "$method: missing header");
    for my $case (@cases) {
        my ($value, $expected, $label) = @$case;
        my $hx = Uniform::HTMX->new(in => { $name => $value });
        is($hx->$method(), $expected, "$method: $label");
    }
}

# A generous timeout catches a return to quadratic trimming without
# requiring a precise timing measurement. On platforms without alarm(),
# use smaller inputs and still check the same parsing behavior.
my $has_alarm = ($Config{d_alarm} || '') eq 'define';
my $padding = ' ' x ($has_alarm ? 262144 : 16384);
{
    local $SIG{ALRM} = sub { die "Boolean header check exceeded 5 seconds\n" }
        if $has_alarm;
    my $completed = eval {
        alarm 5 if $has_alarm;
        for my $header (@headers) {
            my ($method, $name) = @$header;
            (my $env_name = 'HTTP_' . uc($name)) =~ tr/-/_/;
            for my $case (
                [ 'a' . $padding . 'b', 0, 'long interior whitespace' ],
                [ 'true' . $padding . 'x', 0, 'long invalid suffix' ],
                [ $padding . 'TrUe' . $padding, 1, 'long valid padding' ],
                [ $padding, 0, 'long whitespace-only value' ],
            ) {
                my ($value, $expected, $label) = @$case;
                my $hx = Uniform::HTMX->new(in => { $env_name => $value });
                is($hx->$method(), $expected, "$method: $label");
            }
        }
        1;
    };
    my $error = $@;
    alarm 0 if $has_alarm;
    ok($completed, 'long boolean headers complete without timeout')
        or diag($error);
}

done_testing();
