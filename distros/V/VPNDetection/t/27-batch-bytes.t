use strict;
use warnings;

use lib 't/lib';

use Test::More;
use VPNDetection;
use VPNDetectionTest::Origin;

# POST /batch reads at most 3 MB of body and refuses a longer one whole, with a
# 413, so a batch is cut by its bytes as well as by its addresses.

my $LIMIT = 3 * 1024 * 1024;

my @sizes;
my $origin = VPNDetectionTest::Origin->new(sub {
    my ($c) = @_;
    push @sizes, length $c->req->body;
    return $c->render(json => { error => 'request body too large' }, status => 413) if $sizes[-1] > $LIMIT;
    my (%results, %errors);
    for my $ip (@{ $c->req->json->{ips} }) {
        if ($ip =~ /\A[0-9.]+\z/) { $results{$ip} = { ip => $ip, is_vpn => \0 } }
        else { $errors{$ip} = { status => 400, error => 'not a valid IP address' } }
    }
    $c->render(json => { results => \%results, errors => \%errors });
});

sub addresses {
    return map { '9.9.' . int($_ / 250) . '.' . ($_ % 250) } 0 .. $_[0] - 1;
}

sub client {
    return VPNDetection->new(base_url => $origin->url, api_key => 'k', retries => 0);
}

sub answered {
    my ($answers, @ips) = @_;
    return scalar grep { ref $answers->{$_} eq 'VPNDetection::Result' } @ips;
}

subtest 'over-long lines fail no address sent with them' => sub {
    @sizes = ();
    my @good = addresses(600);
    my @junk = map { sprintf('%04d', $_) . 'x' x 8996 } 0 .. 399;
    my $answers = client()->lookup_batch([@good, @junk]);
    is answered($answers, @good), 600, 'every address is answered';
    is scalar(grep { $answers->{$_}->isa('VPNDetection::Error') && $answers->{$_}->status == 400 } @junk),
        400, 'and every line has its own error';
    is scalar(grep { $_ > $LIMIT } @sizes), 0, 'no request passed the limit';
};

subtest 'a line too long for any request is sent alone, and the 413 is its own' => sub {
    @sizes = ();
    my $long = 'x' x 3_200_000;
    my $answers = client()->lookup_batch(['9.9.9.9', $long, '1.1.1.1']);
    is answered($answers, '9.9.9.9', '1.1.1.1'), 2, 'the addresses beside it are answered';
    my $error = $answers->{$long};
    ok $error && $error->isa('VPNDetection::Error'), 'it carries an error' or return;
    is $error->kind, 'bad_request', 'a bad_request';
    is $error->status, 413, "the API's 413";
};

subtest 'the bytes counted are the bytes sent, agents and escapes included' => sub {
    @sizes = ();
    # A slash, a quote, a control character and an accented letter each take more
    # bytes than the one character they are.
    my $agent = qq{Mozilla/5.0 "\x{e9}\x{1}" } x 200;
    my @good = addresses(1000);
    my $answers = client()->lookup_batch(\@good, user_agents => { map { $_ => $agent } @good }, concurrency => 1);
    is answered($answers, @good), 1000, 'every address is answered';
    cmp_ok scalar @sizes, '>', 1, 'in more than one request';
    is scalar(grep { $_ > $LIMIT } @sizes), 0, 'none past the limit';
    is scalar(grep { $_ < $LIMIT - 8000 } @sizes[0 .. $#sizes - 1]), 0, 'and each but the last is full';
};

done_testing;
