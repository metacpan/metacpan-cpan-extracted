use strict;
use warnings;
use Test::More;
use Plack::Test;
use Plack::Builder;
use HTTP::Request::Common;

sub request {
    my ($app) = @_;
    my $wrapped = builder { enable 'SecureHeaders'; $app };
    my $res;
    test_psgi $wrapped, sub { $res = shift->(GET '/') };
    return $res;
}

my @type = ('Content-Type' => 'text/plain');

for my $case (
    [ delayed => sub { sub { shift->([ 200, [@type], ['HELLO'] ]) } } ],
    [ streaming => sub { sub { my $writer = shift->([ 200, [@type] ]); $writer->write('HELLO'); $writer->close } } ],
) {
    my ($name, $app) = @$case;
    my $res = request($app);
    is $res->content, 'HELLO', "$name: body";
    is $res->header('X-Frame-Options'), 'SAMEORIGIN', "$name: headers";
}

for my $status (204, 304) {
    is request(sub { [ $status, [], [] ] })->code, $status, "$status without Content-Type";
}

for my $type ('text/html; charseT=utf-8', 'text/html;charset="utf-8"', 'text/html; a="x;y"; charset=utf-8', 'text/html; foo; charset = utf-8') {
    is request(sub { [ 200, [ 'Content-Type' => $type ], [''] ] })->code, 200, "accepts $type";
}

for my $type ('text/html; x-charset=utf-8', 'text/html; note="; charset=utf-8"', 'text/html; charset=""', 'text/html; charset="   "', 'text/html; note="; charset=utf-8') {
    is request(sub { [ 200, [ 'Content-Type' => $type ], [''] ] })->code, 500, "rejects $type";
}

{
    my $app = Plack::Middleware::SecureHeaders->wrap(sub {
        [ 200, [ @type, 'Content-Security-Policy' => undef ], [] ]
    });
    my $headers = $app->({})->[1];
    is_deeply [ grep { !defined } @$headers ], [], 'no undefined value';
    ok !grep({ $_ eq 'Content-Security-Policy' } @$headers), 'the header is removed';
}

done_testing;
