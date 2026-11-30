#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use B ();
use overload ();
use Math::BigInt;
use Crypt::Symmetric::Primitives;
use Crypt::Symmetric::Primitives::BLAKE2b;

# An argument may be a scalar whose value is fetched when it is read: a tied
# one, a capture variable, an element of a tied array. Every function here is
# called with each of its arguments as such a scalar in turn, and must answer
# as it does for the plain value, after one fetch and no more.
# The scalar is undef before it is tied, so that nothing the function could
# learn from it without fetching is true.

my $tied  = 'Crypt::Symmetric::Primitives::Fetched';
my $stood = 'Crypt::Symmetric::Primitives::Stood';
{
    no strict 'refs';
    *{"${tied}::TIESCALAR"} = sub { return bless { value => $_[1], fetched => 0, stored => 0 }, $_[0] };
    *{"${tied}::FETCH"}     = sub { $_[0]{fetched}++; return $_[0]{value} };
    *{"${tied}::STORE"}     = sub { $_[0]{stored}++; $_[0]{value} = $_[1]; return };
}
overload::OVERLOAD($stood, '""' => sub { $_[0]{said}++; return $_[0]{text} }, fallback => 1);

sub flat {
    my ($thing) = @_;
    return 'undef' unless defined $thing;
    return '[' . join(',', map { flat($_) } @$thing) . ']' if ref $thing eq 'ARRAY';
    return 'object ' . $thing->hexdigest if ref $thing;
    return unpack 'H*', $thing;
}

# What a call gave: its list, flattened, or the message it died with.
sub outcome {
    my $code = shift;
    my @got;
    return 'died: ' . $@ unless eval { @got = $code->(@_); 1 };
    return join ' ', 'gave', map { flat($_) } @got;
}

my $key    = 'k' x 32;
my $sealed = Crypt::Symmetric::Primitives::seal($key, 'n' x 24, 'the plain text', 'bound to this');

# Three rows whose answer has to turn on the value they are given, or the row
# says nothing: whether random bytes then fail, and whether memory then does.
my $random_fails = sub {
    Crypt::Symmetric::Primitives::_random_fails(@_);
    my $drawn = eval { Crypt::Symmetric::Primitives::random_bytes(8); 1 } ? 'drawn' : 'refused';
    Crypt::Symmetric::Primitives::_random_fails(0);
    return $drawn;
};
my $allocator_hook = sub {
    Crypt::Symmetric::Primitives::_allocator_hook(@_);
    my $had = eval { Crypt::Symmetric::Primitives::argon2id(password => 'p', salt => 'saltsalt', memory => 16, passes => 1); 1 } ? 'had' : 'refused';
    Crypt::Symmetric::Primitives::_allocator_restore();
    return $had;
};

# add gives back the scalar it was called on, and reading that would be a
# second fetch, so what it did is read from the object itself.
my $made;
my @calls = (
    [ 'Crypt::Symmetric::Primitives::random_bytes',           sub { length Crypt::Symmetric::Primitives::random_bytes(@_) }, 24 ],
    [ 'Crypt::Symmetric::Primitives::_random_fails',          $random_fails, 0 ],
    [ 'Crypt::Symmetric::Primitives::_random_fails',          $random_fails, 1 ],
    [ 'Crypt::Symmetric::Primitives::equal',                  \&Crypt::Symmetric::Primitives::equal, 'abc', 'abc' ],
    [ 'Crypt::Symmetric::Primitives::_lock_memory',           sub { defined Crypt::Symmetric::Primitives::_lock_memory(@_) ? 'answered' : 'undef' }, 4096 ],
    [ 'Crypt::Symmetric::Primitives::_lock_memory',           sub { eval { Crypt::Symmetric::Primitives::_lock_memory(@_); 1 } ? 'answered' : "refused: $@" }, 17 * 1024 * 1024 ],
    [ 'Crypt::Symmetric::Primitives::blake2b',                \&Crypt::Symmetric::Primitives::blake2b, 'message', 32, 'secret' ],
    [ 'Crypt::Symmetric::Primitives::_blake2b_long',          \&Crypt::Symmetric::Primitives::_blake2b_long, 'message', 100 ],
    [ 'Crypt::Symmetric::Primitives::_blake2b_from_counter',  \&Crypt::Symmetric::Primitives::_blake2b_from_counter, 'message', "\1" . "\0" x 7, "\0" x 8 ],
    [ 'Crypt::Symmetric::Primitives::argon2id',               \&Crypt::Symmetric::Primitives::argon2id,
        password => 'the password', salt => 'saltsalt', secret => 'a secret', data => 'some data',
        memory => 8, passes => 1, lanes => 1, bytes => 16 ],
    [ 'Crypt::Symmetric::Primitives::_allocator_hook',        $allocator_hook, -1 ],
    [ 'Crypt::Symmetric::Primitives::_allocator_hook',        $allocator_hook, 0 ],
    [ 'Crypt::Symmetric::Primitives::_allocator_resize',      \&Crypt::Symmetric::Primitives::_allocator_resize, 100, 200 ],
    [ 'Crypt::Symmetric::Primitives::seal',                   \&Crypt::Symmetric::Primitives::seal, $key, 'n' x 24, 'the plain text', 'bound to this' ],
    [ 'Crypt::Symmetric::Primitives::open_sealed',            \&Crypt::Symmetric::Primitives::open_sealed, $key, 'n' x 24, $sealed, 'bound to this' ],
    [ 'Crypt::Symmetric::Primitives::_chacha20',              \&Crypt::Symmetric::Primitives::_chacha20, $key, 'n' x 12, 1, 'some data' ],
    [ 'Crypt::Symmetric::Primitives::_hchacha20',             \&Crypt::Symmetric::Primitives::_hchacha20, $key, 'n' x 16 ],
    [ 'Crypt::Symmetric::Primitives::_poly1305',              \&Crypt::Symmetric::Primitives::_poly1305, $key, 'one piece', 'and another' ],
    [ 'Crypt::Symmetric::Primitives::_chacha20poly1305',      \&Crypt::Symmetric::Primitives::_chacha20poly1305, $key, 'n' x 12, 'the plain text', 'bound to this' ],
    [ 'Crypt::Symmetric::Primitives::_abi_ptr',               sub { Crypt::Symmetric::Primitives::_abi_ptr(@_) != 0 ? 'a table' : 'none' }, 1, 16 ],
    [ 'Crypt::Symmetric::Primitives::BLAKE2b::new',          sub { Crypt::Symmetric::Primitives::BLAKE2b::new(@_)->add('abc') },
        'Crypt::Symmetric::Primitives::BLAKE2b', bytes => 32, key => 'secret', salt => 'some salt', personal => 'for this' ],
    [ 'Crypt::Symmetric::Primitives::BLAKE2b::add',           sub { Crypt::Symmetric::Primitives::BLAKE2b::add(@_); $made->hexdigest },
        sub { $made = Crypt::Symmetric::Primitives::BLAKE2b->new(bytes => 24) }, 'one piece', 'and another' ],
    [ 'Crypt::Symmetric::Primitives::BLAKE2b::digest',        sub { Crypt::Symmetric::Primitives::BLAKE2b::digest(@_) },
        sub { Crypt::Symmetric::Primitives::BLAKE2b->new(bytes => 24)->add('abc') } ],
    [ 'Crypt::Symmetric::Primitives::BLAKE2b::hexdigest',     sub { Crypt::Symmetric::Primitives::BLAKE2b::hexdigest(@_) },
        sub { Crypt::Symmetric::Primitives::BLAKE2b->new(bytes => 24)->add('abc') } ],
);

# The ones with nothing to pass, the one that changes what it is given, which
# is tried on its own below, and what perl calls for itself.
my %apart = map { $_ => 1 } qw(
    Crypt::Symmetric::Primitives::_random_source Crypt::Symmetric::Primitives::_allocator_restore
    Crypt::Symmetric::Primitives::_allocator_calls Crypt::Symmetric::Primitives::_allocator_live
    Crypt::Symmetric::Primitives::_wipe Crypt::Symmetric::Primitives::bootstrap
    Crypt::Symmetric::Primitives::_errors Crypt::Symmetric::Primitives::_error_count
    Crypt::Symmetric::Primitives::_abi_version Crypt::Symmetric::Primitives::import
);

{
    my %listed = map { $_->[0] => 1 } @calls;
    my @missed;
    for my $space ('Crypt::Symmetric::Primitives', 'Crypt::Symmetric::Primitives::BLAKE2b') {
        no strict 'refs';
        for my $name (sort keys %{"${space}::"}) {
            next unless ref \${"${space}::"}{$name} eq 'GLOB';
            my $code = *{"${space}::$name"}{CODE} or next;
            next unless B::svref_2object($code)->XSUB;
            push @missed, "${space}::$name" unless $listed{"${space}::$name"} || $apart{"${space}::$name"};
        }
    }
    is_deeply(\@missed, [], 'every function of the engine is in the list below, or is set apart with a reason');
    cmp_ok(scalar @calls, '>=', 24, 'and the list is the size it was');
}

# A code reference among the arguments makes a fresh value for each call.
sub fresh { map { ref $_ eq 'CODE' ? $_->() : $_ } @_ }

{
    my (@plain_died, @differ, @fetches, $tried);
    for my $call (@calls) {
        my ($name, $code, @spec) = @$call;
        my $plain = outcome($code, fresh(@spec));
        push @plain_died, "$name: $plain" if $plain =~ /\Adied/;
        for my $at (0 .. $#spec) {
            my @args = fresh(@spec);
            my $value = $args[$at];
            undef $args[$at];
            tie $args[$at], $tied, $value;
            my $got = outcome($code, @args);
            my $fetched = tied($args[$at])->{fetched};
            untie $args[$at];
            $tried++;
            push @differ,  "$name, argument $at: $got" if $got ne $plain;
            push @fetches, "$name, argument $at: $fetched" if $fetched != 1;
        }
    }
    is_deeply(\@plain_died, [], 'every call in the list is one that works');
    is_deeply(\@differ, [], "each of $tried arguments given as a tied scalar is answered as the plain value is");
    is_deeply(\@fetches, [], 'and each was fetched once');
}

# ---- reading one argument changes another -------------------------------- #

my $runs = 'Crypt::Symmetric::Primitives::Runs';
{
    no strict 'refs';
    *{"${runs}::TIESCALAR"} = sub { return bless { code => $_[1] }, $_[0] };
    *{"${runs}::FETCH"}     = sub { return $_[0]{code}->() };
}

{
    # Reading an argument can run Perl code, and that code can put another
    # value in another argument, in a new place in memory. Whatever a door
    # then answers must be what it answers for the argument as it was, or as
    # it was left: never for bytes that are no longer anyone's.
    my (@neither, $tried);
    local $SIG{__WARN__} = sub { };
    for my $call (@calls) {
        my ($name, $code, @spec) = @$call;
        for my $i (0 .. $#spec) {
            next if ref $spec[$i];
            my $other = reverse $spec[$i];
            next if $other eq $spec[$i];
            my @changed = @spec;
            $changed[$i] = $other;
            my %fine = map { $_ => 1 } outcome($code, fresh(@spec)), outcome($code, fresh(@changed));
            for my $j (0 .. $#spec) {
                next if $j == $i;
                my @args  = fresh(@spec);
                my $value = $args[$j];
                undef $args[$j];
                tie $args[$j], $runs, sub {
                    $args[$i] = $other . ('.' x 70_000);
                    substr($args[$i], length $other) = '';
                    return $value;
                };
                my $got = outcome($code, @args);
                untie $args[$j];
                $tried++;
                push @neither, "$name, argument $j changes argument $i: $got" unless $fine{$got};
            }
        }
    }
    is_deeply(\@neither, [], "in $tried calls where reading one argument replaced another, the answer is for the old value or the new");
}

{
    # The reading of one argument can also TIE another, one that was read
    # already and was plain when it was. Nothing may then be fetched from it
    # a second time, late, with a pointer already taken into a third.
    my (@neither, $tried);
    local $SIG{__WARN__} = sub { };
    for my $call (@calls) {
        my ($name, $code, @spec) = @$call;
        for my $i (0 .. $#spec) {
            next if ref $spec[$i];
            my $other = reverse $spec[$i];
            next if $other eq $spec[$i];
            my @changed = @spec;
            $changed[$i] = $other;
            my %fine = map { $_ => 1 } outcome($code, fresh(@spec)), outcome($code, fresh(@changed));
            for my $j (0 .. $#spec) {
                next if $j == $i;
                my @args  = fresh(@spec);
                my $value = $args[$j];
                undef $args[$j];
                tie $args[$j], $runs, sub {
                    tie $args[$i], $runs, sub { return $other . ('.' x 70_000) x 0 };
                    return $value;
                };
                my $got = outcome($code, @args);
                untie $args[$j];
                untie $args[$i];
                $tried++;
                push @neither, "$name, argument $j ties argument $i: $got"
                    unless $fine{$got} || $got =~ /\Adied: an argument was changed while the others were being read/;
            }
        }
    }
    is_deeply(\@neither, [], "in $tried calls where reading one argument tied another, the answer is for the old value or the new, or the call is refused");
}

{
    # A number given as text is read as the text says, and never as the
    # floating point number nearest to it.
    my $base = unpack 'H*', Crypt::Symmetric::Primitives::blake2b('abc', 10);
    my (@not_ten, @taken);
    for my $spelt ('10', ' 10', '10 ', "10\n", "\t10", '+10', '10.', '10.0', '10.000', '010', '0010') {
        my $got = eval { unpack 'H*', Crypt::Symmetric::Primitives::blake2b('abc', $spelt) };
        push @not_ten, "'$spelt': " . ($got // $@) unless defined $got && $got eq $base;
    }
    is_deeply(\@not_ten, [], 'ten is ten however it is spelt: with spaces round it, a sign, noughts before it or a point and noughts after it');
    for my $spelt ('10.00000000000000000001', '9.99999999999999999999', '1e1', '1.0e1', '1E1', '0x0a', '0b1010', '10abc', '', ' ', '.',
            '-', '+', '1 0', '10.5', '10.01', '.10', 'ten', '1_0', "10\0", '10,0', "\x{661}\x{660}", '9007199254740993', '1' x 30) {
        my $got = eval { unpack 'H*', Crypt::Symmetric::Primitives::blake2b('abc', $spelt) };
        push @taken, "'$spelt' was taken" if defined $got;
        push @taken, "'$spelt': $@" if !defined $got && $@ !~ /\Ablake2b: the length is a whole number at /;
    }
    is_deeply(\@taken, [], 'and text that says anything else is not a number: a fraction that only rounds to a whole number, an exponent, a word');
    my @objects = grep { !/\Adied: .*whole number/s }
        outcome(\&Crypt::Symmetric::Primitives::blake2b, 'abc', Math::BigInt->new(32)),
        outcome(\&Crypt::Symmetric::Primitives::argon2id, password => 'p', salt => 's' x 16, memory => Math::BigInt->new(64), passes => 1),
        outcome(\&Crypt::Symmetric::Primitives::random_bytes, Math::BigInt->new(8)),
        outcome(\&Crypt::Symmetric::Primitives::_lock_memory, Math::BigInt->new(16)),
        outcome(\&Crypt::Symmetric::Primitives::_blake2b_long, 'abc', Math::BigInt->new(32)),
        outcome(\&Crypt::Symmetric::Primitives::_chacha20, $key, 'n' x 12, Math::BigInt->new(1), 'some data'),
        outcome(sub { Crypt::Symmetric::Primitives::BLAKE2b->new(bytes => Math::BigInt->new(32)) });
    is_deeply(\@objects, [], 'a reference is not a number at any door, whatever it would turn itself into');
}

{
    # A FETCH that dies is the caller's death, passed on, from every argument.
    my (@other, $tried);
    for my $call (@calls) {
        my ($name, $code, @spec) = @$call;
        for my $j (0 .. $#spec) {
            my @args = fresh(@spec);
            undef $args[$j];
            tie $args[$j], $runs, sub { die "the fetch died\n" };
            my $got = outcome($code, @args);
            untie $args[$j];
            $tried++;
            push @other, "$name, argument $j: $got"
                if $got ne "died: the fetch died\n" && $got ne 'gave ' . unpack('H*', "refused: the fetch died\n");
        }
    }
    is_deeply(\@other, [], "each of $tried arguments whose reading dies takes the call with it, and nothing else happens");
}

{
    # A warning handler is Perl code as well. Here it replaces the key while
    # the data, which is undef, is being read.
    my $key = 'k' x 32;
    local $SIG{__WARN__} = sub {
        $key = ('K' x 32) . ('.' x 200_000);
        substr($key, 32) = '';
    };
    is(outcome(\&Crypt::Symmetric::Primitives::blake2b, undef, 32, $key), outcome(\&Crypt::Symmetric::Primitives::blake2b, '', 32, 'K' x 32),
        'a key replaced by a warning handler while the data was read is used as it was left');
    $key = 'k' x 32;
    is(outcome(\&Crypt::Symmetric::Primitives::seal, $key, 'n' x 24, undef, 'bound'),
       outcome(\&Crypt::Symmetric::Primitives::seal, 'K' x 32, 'n' x 24, '', 'bound'),
       'and so is a seal key replaced while the plaintext was read');
    $key = 'k' x 32;
    local $SIG{__WARN__} = sub { $key = "\x{263a}" x 32 };
    like(outcome(\&Crypt::Symmetric::Primitives::seal, $key, 'n' x 24, undef, 'bound'),
        qr/\Adied: an argument was changed while the others were being read/,
        'a key that a handler left as something that is not bytes is refused');
}

# ---- an argument that may be left out ------------------------------------ #

# These are the ones tested for being there at all. A tied scalar keeps the
# flags of the last value fetched from it, so each is tried both ways round:
# one that was undef and now holds a value, and one that held a value and is
# now undef.
my @optional = (
    [ 'the key of blake2b',        \&Crypt::Symmetric::Primitives::blake2b,     2, 'message', 32, 'secret' ],
    [ 'the length of blake2b',     \&Crypt::Symmetric::Primitives::blake2b,     1, 'message', 24, 'secret' ],
    [ 'the data bound by seal',    \&Crypt::Symmetric::Primitives::seal,        3, $key, 'n' x 24, 'the plain text', 'bound to this' ],
    [ 'the data bound to a seal',  \&Crypt::Symmetric::Primitives::open_sealed, 3, $key, 'n' x 24, $sealed, 'bound to this' ],
    [ 'the secret of argon2id',    \&Crypt::Symmetric::Primitives::argon2id,    5,
        password => 'the password', salt => 'saltsalt', secret => 'a secret', memory => 8, passes => 1, bytes => 16 ],
    [ 'the data of argon2id',      \&Crypt::Symmetric::Primitives::argon2id,    5,
        password => 'the password', salt => 'saltsalt', data => 'some data', memory => 8, passes => 1, bytes => 16 ],
);
for my $case (@optional) {
    my ($name, $code, $at, @spec) = @$case;
    my @without = @spec;
    $without[$at] = undef;
    my ($with, $bare) = (outcome($code, @spec), outcome($code, @without));
    isnt($with, $bare, "$name changes the answer");

    my @args = @spec;
    tie $args[$at], $tied, undef;
    { no warnings 'void'; my $read = $args[$at]; }
    tied($args[$at])->{value} = $spec[$at];
    is(outcome($code, @args), $with, "$name is used when it comes from a scalar last read as undef");
    untie $args[$at];

    @args = @spec;
    tie $args[$at], $tied, $spec[$at];
    { my $read = $args[$at]; }
    tied($args[$at])->{value} = undef;
    is(outcome($code, @args), $bare, "and is left out when the scalar held one once and is undef now");
    untie $args[$at];
}

{
    my $keyed = unpack 'H*', Crypt::Symmetric::Primitives::blake2b('message', 32, 'secret');
    my $bare  = unpack 'H*', Crypt::Symmetric::Primitives::blake2b('message', 32);
    # A capture variable keeps the flags of its last reading too, so each is
    # read as undef first.
    my $stale = sub { 'x' =~ /x|(y)/ or die 'the pattern did not match'; my $read = $1; return };
    $stale->();
    'the key is secret' =~ /is (\w+)\z/ or die 'the pattern did not match';
    is(unpack('H*', Crypt::Symmetric::Primitives::blake2b('message', 32, $1)), $keyed, 'a key given in $1 is a key');
    isnt($keyed, $bare, 'which is not the hash without one');

    my $whole = unpack 'H*', Crypt::Symmetric::Primitives::seal($key, 'n' x 24, 'the plain text', 'bound');
    $stale->();
    'bound' =~ /(.+)/ or die 'the pattern did not match';
    is(unpack('H*', Crypt::Symmetric::Primitives::seal($key, 'n' x 24, 'the plain text', $1)), $whole, 'data to bind given in $1 is bound');
    is(Crypt::Symmetric::Primitives::open_sealed($key, 'n' x 24, pack('H*', $whole), $1), 'the plain text', 'and opens what was sealed with it');
    'other' =~ /(.+)/ or die 'the pattern did not match';
    is(Crypt::Symmetric::Primitives::open_sealed($key, 'n' x 24, pack('H*', $whole), $1), undef, 'where other data in $1 opens nothing');

    # A piece of a string given as an argument is fetched when it is read too.
    my $line = 'key=secret;bound';
    is(unpack('H*', Crypt::Symmetric::Primitives::blake2b('message', 32, substr($line, 4, 6))), $keyed, 'a key cut from a string with substr is a key');
    is(unpack('H*', Crypt::Symmetric::Primitives::seal($key, 'n' x 24, 'the plain text', substr($line, 11))), $whole,
        'and data to bind cut from one is bound');
    is(length Crypt::Symmetric::Primitives::blake2b('message', substr('32 bytes', 0, 2)), 32, 'as a length cut from one is a length');

    my %cost = (password => 'the password', salt => 'saltsalt', memory => 8, passes => 1, bytes => 16);
    my $secret = unpack 'H*', Crypt::Symmetric::Primitives::argon2id(%cost, secret => 'a secret');
    $stale->();
    'a secret' =~ /(.+)/ or die 'the pattern did not match';
    is(unpack('H*', Crypt::Symmetric::Primitives::argon2id(%cost, secret => $1)), $secret, 'a secret given to argon2id in $1 is used');
    isnt($secret, unpack('H*', Crypt::Symmetric::Primitives::argon2id(%cost)), 'which is not the hash without one');
}

# ---- the same scalar in two places ---------------------------------------- #

{
    # A tied scalar that gives a longer string each time it is read moves its
    # bytes at each read. Given as two arguments at once, the first read must
    # not be left pointing at what the second let go of.
    my $grows = 'Crypt::Symmetric::Primitives::Grows';
    {
        no strict 'refs';
        *{"${grows}::TIESCALAR"} = sub { return bless { reads => 0 }, $_[0] };
        *{"${grows}::FETCH"}     = sub { my $n = $_[0]{reads}++; return ('k' x 32) . ('x' x (40000 * $n)) };
    }
    my $both;
    tie $both, $grows;
    my $got = outcome(\&Crypt::Symmetric::Primitives::equal, $both, $both);
    is($got, 'gave ', 'one tied scalar read twice is two values, each of them whole, and they are not equal');
    untie $both;
    tie $both, $grows;
    like(outcome(\&Crypt::Symmetric::Primitives::blake2b, $both, 32, $both), qr/\Adied: a blake2b key is at most 64 bytes/,
        'given as data and as key, the key is its second value, which is too long to be one');
    untie $both;

    # Reading one argument may run code that changes another. Every argument
    # is read before any is used, so the other is used as that code left it.
    my $moved = 'k' x 32;
    my $late;
    tie $late, $runs, sub {
        $moved = ('K' x 32) . ('.' x 200_000);
        substr($moved, 32) = '';
        return 'n' x 24;
    };
    is(outcome(\&Crypt::Symmetric::Primitives::seal, $moved, $late, 'the plain text', 'bound'),
       outcome(\&Crypt::Symmetric::Primitives::seal, 'K' x 32, 'n' x 24, 'the plain text', 'bound'),
       'a key that the reading of the nonce replaced is used as it was left');
    untie $late;
}

# ---- an object that turns itself into a string ---------------------------- #

{
    my $data = bless { text => 'message', said => 0 }, $stood;
    my $pass = bless { text => 'secret', said => 0 }, $stood;
    is(outcome(\&Crypt::Symmetric::Primitives::blake2b, $data, 32, $pass), outcome(\&Crypt::Symmetric::Primitives::blake2b, 'message', 32, 'secret'),
        'data and a key may each be an object that turns itself into a string');
    is("$data->{said} $pass->{said}", '1 1', 'each asked once');
}

# ---- the one that changes its argument ------------------------------------ #

{
    my $buffer;
    tie $buffer, $tied, 'secret bytes';
    Crypt::Symmetric::Primitives::_wipe($buffer);
    my $state = tied $buffer;
    is(unpack('H*', $state->{value}), '00' x 12, 'wiping a tied scalar stores the wiped bytes back in it');
    is("$state->{fetched} $state->{stored}", '1 1', 'after one fetch, with one store');
}

done_testing;
