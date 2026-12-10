# Test origin: AI
use Test2::V0;
use Test2::API qw/intercept/;
use Test2::Util qw/CAN_REALLY_FORK/;

BEGIN { delete $ENV{TEST2_UUID_BACKEND} }

use Test2::Util::UUID ();
require Test2::Plugin::UUID;

my $V7 = qr/^[0-9A-F]{8}-[0-9A-F]{4}-7[0-9A-F]{3}-[89AB][0-9A-F]{3}-[0-9A-F]{12}$/;

sub builtin {
    Test2::Util::UUID->clear_cache;
    return Test2::Util::UUID->get_gen_uuid(backends => ['builtin'], @_);
}

sub check_builtin {
    my $subs = builtin(@_);
    my $gen  = $subs->{gen_uuid};

    is($subs->{GEN_UUID_BACKEND}->(), 'builtin', "Using the built-in backend");

    my @ids = map { $gen->() } 1 .. 10_000;
    is([grep { $_ !~ $V7 } @ids], [], "Every id is an upper case version 7 UUID");

    my %seen;
    is([grep { $seen{$_}++ } @ids], [], "No duplicates in a tight loop");

    my $bin = $subs->{uuid2bin}->($ids[0]);
    is(length($bin),                    16,      "Binary form is 16 bytes");
    is($subs->{bin2uuid}->($bin),       $ids[0], "Binary round trip");
    is($subs->{uuid2bin}->(lc $ids[0]), $bin,    "Lower case input gives the same bytes");

    my $now = int(time() * 1000);
    my ($high, $low) = split /-/, $ids[-1];
    my $ms = hex($high) * 65536 + hex($low);
    ok(abs($now - $ms) < 60_000, "Timestamp is the current Unix time in milliseconds");

    return unless CAN_REALLY_FORK;

    pipe(my $r, my $w) or die "Could not open a pipe: $!";
    my $pid = fork // die "Could not fork: $!";
    unless ($pid) {
        close($r);
        print $w $gen->(), "\n" for 1 .. 1000;
        close($w);
        exit 0;
    }

    close($w);
    my @parent = map { $gen->() } 1 .. 1000;
    chomp(my @child = <$r>);
    waitpid($pid, 0);

    is(scalar(@child), 1000, "Got the ids from the child");
    my %parent = map { $_ => 1 } @parent, @ids;
    is([grep { $parent{$_} } @child], [], "The forked child generated ids distinct from the parent");
}

subtest builtin_urandom => sub {
    skip_all "/dev/urandom is not readable" unless -r '/dev/urandom';
    check_builtin();
};

subtest builtin_rand => sub {
    check_builtin(_urandom => '/nonexistent/urandom');
};

subtest default_without_uuid => sub {
    local @INC = (sub { die "Can't locate UUID.pm (hidden by test)\n" if $_[1] eq 'UUID.pm'; return }, @INC);
    local $INC{'UUID.pm'};
    delete $INC{'UUID.pm'};

    Test2::Util::UUID->clear_cache;
    my $subs = Test2::Util::UUID->get_gen_uuid(warn => 0);
    is($subs->{GEN_UUID_BACKEND}->(), 'builtin', "The built-in backend is the default when UUID is missing");
    like($subs->{gen_uuid}->(), $V7, "Generated a version 7 UUID");
};

subtest default_with_uuid => sub {
    skip_all "UUID 0.35 or newer is not installed" unless eval { require UUID; UUID->VERSION('0.35'); 1 };

    Test2::Util::UUID->clear_cache;
    my $subs = Test2::Util::UUID->get_gen_uuid(warn => 0);

    is($subs->{GEN_UUID_BACKEND}->(), 'UUID', "UUID is the default backend");
    like($subs->{gen_uuid}->(), $V7, "Generated a version 7 UUID") for 1 .. 10;
};

subtest plugin => sub {
    Test2::Util::UUID->clear_cache;

    like(Test2::Plugin::UUID->apply_plugin(warn => 0), qr/^(?:UUID|builtin)$/, "Plugin uses a version 7 backend by default");

    my $events = intercept { ok(1) };
    like($events->[0]->uuid, $V7, "Events get version 7 UUIDs");
};

done_testing;
