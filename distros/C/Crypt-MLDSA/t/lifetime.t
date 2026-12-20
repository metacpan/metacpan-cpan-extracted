use v5.24;
use warnings;
use Config;
use Test::More;
use Scalar::Util qw(blessed weaken);
use Storable ();
use Crypt::MLDSA;

my $set = 'ML-DSA-87';
my $sk = Crypt::MLDSA::PrivateKey->generate($set);
my $pk = $sk->public_key;

for my $key ($sk, $pk) {
    my $class = ref $key;
    eval { Storable::freeze($key) };
    like $@, qr/Cannot serialize/, "$class blocks Storable freeze";
    eval { Storable::dclone($key) };
    like $@, qr/Cannot serialize/, "$class blocks Storable clone";
    eval { $key->STORABLE_thaw(0, '') };
    like $@, qr/Cannot deserialize/, "$class blocks Storable thaw";
}

{
    my $temp = Crypt::MLDSA::PrivateKey->from_seed($set, $sk->export_seed);
    my $public = $temp->public_key;
    my $weak = $temp;
    weaken $weak;
    undef $temp;
    ok !defined $weak, 'public key does not retain private key';
    is $public->export_raw, $pk->export_raw, 'public key owns its bytes';
}

SKIP: {
    skip 'Perl without ithreads', 5 unless $Config{useithreads};
    require threads;
    my $thread = threads->create(sub {
        my $local = Crypt::MLDSA::PrivateKey->generate($set);
        my $sig = $local->sign('');
        return [!blessed($sk) && !blessed($pk),
                $local->public_key->verify($sig, '')];
    });
    my $result = $thread->join;
    ok $result->[0], 'CLONE_SKIP excludes both key types';
    ok $result->[1], 'independent thread key';

    no warnings 'redefine';
    local *Crypt::MLDSA::_Key::CLONE_SKIP = sub { 0 };
    my $errors = threads->create(sub {
        eval { $sk->public_key };
        my $error = $@;
        eval { $pk->export_raw };
        return [$error, $@];
    })->join;
    like $errors->[0], qr/Invalid/, 'cloned private key is invalid';
    like $errors->[1], qr/Invalid/, 'cloned public key is invalid';
    ok $pk->verify($sk->sign(''), ''), 'parent keys survive';
}

SKIP: {
    skip 'Perl without fork', 2 unless $Config{d_fork};
    my $pid = open my $pipe, '-|';
    die $! unless defined $pid;
    if (!$pid) {
        binmode STDOUT;
        print $sk->sign('fork');
        require POSIX;
        STDOUT->flush;
        POSIX::_exit(0);
    }
    local $/;
    my $sig = <$pipe>;
    close $pipe or die 'child failed';
    ok $pk->verify($sig, 'fork'), 'child key';
    isnt $sk->sign('fork'), $sig, 'fresh randomness';
}
done_testing;
