use strict;
use warnings;

# Skipped without the libraries: the other tests of this distribution only need Test::More
BEGIN {
    unless (eval { require Test2::V0; require Test2::Tools::FastCheck; 1 }) {
        require Test::More;
        Test::More::plan(skip_all => 'Test2::V0 and Test2::Tools::FastCheck are needed');
    }
}

use Test2::V0;
use Test2::Tools::FastCheck;
use Plack::Middleware::SecureHeaders;

my $name = fc->constant_from('X-Frame-Options', 'x-frame-options', 'X-Request-Id', 'Set-Cookie');
my $header = fc->tuple($name, fc->constant_from('a', 'b', ''));
my $chunks = fc->array(fc->string, max_length => 3);

property 'the status, the body and the given headers are kept' =>
    [ fc->constant_from(200, 404, 500), fc->array($header, max_length => 4), $chunks ], sub {
    my ($status, $headers, $body) = @_;
    my @given = ('Content-Type' => 'text/plain', map { @$_ } @$headers);
    my $app = Plack::Middleware::SecureHeaders->wrap(sub { [ $status, [@given], [@$body] ] });
    my $res = $app->({});
    is $res->[0], $status;
    is $res->[2], $body;
    is [ @{ $res->[1] }[ 0 .. $#given ] ], \@given;
    my @names = map { lc $res->[1][ 2 * $_ ] } 0 .. @{ $res->[1] } / 2 - 1;
    my $given = grep { lc $_->[0] eq 'x-frame-options' } @$headers;
    is scalar(grep { $_ eq 'x-frame-options' } @names), $given || 1;
};

done_testing;
