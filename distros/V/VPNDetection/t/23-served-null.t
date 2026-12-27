use strict;
use warnings;

use lib 't/lib';

use Storable ();
use Test::More;
use VPNDetection;
use VPNDetectionTest;
use VPNDetectionTest::Origin;

# An answer serves no null, so a null anywhere in one makes it unreadable: read as
# absent, or as false, it would say something the API never said.

my $body;
my $origin = VPNDetectionTest::Origin->new(sub {
    my ($c) = @_;
    return $c->render(json => { results => { '9.9.9.1' => $body }, errors => {} }) if $c->req->method eq 'POST';
    $c->render(json => $body);
});
my $client = VPNDetection->new(base_url => $origin->url, retries => 0, cache_size => 0, timeout => 5);

# Every place in a body a null could stand: each member and list entry, at any depth.
sub paths {
    my ($value, @at) = @_;
    my @inner = ref $value eq 'HASH' ? sort keys %$value : ref $value eq 'ARRAY' ? (0 .. $#$value) : ();
    return map {
        my $next = ref $value eq 'HASH' ? $value->{$_} : $value->[$_];
        ([@at, $_], paths($next, @at, $_));
    } @inner;
}

# A copy of a body with a null at one path.
sub nulled {
    my ($value, @path) = @_;
    my $copy = Storable::dclone({ body => $value })->{body};
    my $at = $copy;
    for my $key (@path[0 .. $#path - 1]) {
        $at = ref $at eq 'HASH' ? $at->{$key} : $at->[$key];
    }
    if (ref $at eq 'HASH') { $at->{ $path[-1] } = undef }
    else { $at->[$path[-1]] = undef }
    return $copy;
}

# What a call read: its answer, a capped one's included, or undef.
sub read_by {
    my ($call) = @_;
    my $answer = eval { $call->() };
    my $error = $@;
    return $answer if defined $answer;
    return ref $error ? $error->result : undef;
}

# The paths of $full whose null was not refused.
sub wrongly_read {
    my ($call, $full) = @_;
    my @wrong;
    for my $path (paths($full)) {
        $body = nulled($full, @$path);
        my $answer = eval { $call->() };
        my $error = $@;
        push @wrong, join('.', @$path)
            unless !defined $answer && ref $error && $error->kind eq 'server_error' && $error->status == 200;
    }
    return \@wrong;
}

subtest 'every member of every answer in the shared cases' => sub {
    my @cases = @{ VPNDetectionTest::corpus()->{lookup} };
    ok(@cases, 'the cases are there');
    for my $case (@cases) {
        my $call = sub { $client->lookup('9.9.9.9') };
        $body = $case->{body};
        ok(read_by($call), "$case->{name}: answered as served");
        is_deeply(wrongly_read($call, $case->{body}), [], "$case->{name}: no null is read");
    }
};

subtest 'a user agent verdict and the lists inside details' => sub {
    my $full = {
        ip => '9.9.9.9', is_vpn => \0, is_bot => \1, is_pubproxy => \1, is_bittorrent => \1,
        bot => { agents => ['Googlebot'], categories => ['search'] },
        pubproxy => { protocols => ['http'] }, bittorrent => { clients => ['qbittorrent'] },
        user_agent => { agent => 'Googlebot', kind => 'bot', verdict => 'verified' },
    };
    my $call = sub { $client->lookup('9.9.9.9', user_agent => 'Googlebot') };
    $body = $full;
    ok(eval { $call->() }, 'answered as served') or diag("$@");
    is_deeply(wrongly_read($call, $full), [], 'no null is read');
};

subtest 'in my_ip and a batch entry too' => sub {
    for my $member (qw(is_vpn is_tor hostname)) {
        $body = { ip => '9.9.9.1', is_vpn => \0, $member => undef };
        ok(!eval { $client->my_ip; 1 }, "my_ip: a null $member is refused");
        my $entry = $client->lookup_batch(['9.9.9.1'])->{'9.9.9.1'};
        is(ref $entry && $entry->isa('VPNDetection::Error') && $entry->kind, 'server_error',
            "a batch entry: a null $member is that address's error");
    }
};

subtest 'a member this release does not know may be anything, null included' => sub {
    $body = { ip => '9.9.9.9', is_vpn => \0, added_later => undef };
    ok(eval { $client->lookup('9.9.9.9') }, 'answered') or diag("$@");
};

done_testing();
