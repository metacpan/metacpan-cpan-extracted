#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Config ();
use Crypt::Symmetric::Primitives::BLAKE2b;

sub bytes { $_[0] eq '-' ? '' : pack 'H*', $_[0] }

my $class = 'Crypt::Symmetric::Primitives::BLAKE2b';

open my $fh, '<', 't/data/blake2b.txt' or die "cannot read t/data/blake2b.txt: $!";
my (@bad, $rows);
while (my $line = <$fh>) {
    chomp $line;
    my ($kind, $size, $key, $salt, $personal, $data, $want) = split /\t/, $line;
    next unless $kind eq 'param';
    $rows++;
    my %option = (bytes => $size);
    $option{key}      = bytes($key)      if $key ne '-';
    $option{salt}     = bytes($salt)     if $salt ne '-';
    $option{personal} = bytes($personal) if $personal ne '-';
    my $got = $class->new(%option)->add(bytes($data))->hexdigest;
    push @bad, "line $." if $got ne $want;
}
close $fh;
is($rows, 36, 'the salt and personalisation rows are all there');
is_deeply(\@bad, [], 'every salt, personalisation, key and length agrees');

my $message = join '', map { chr(($_ * 131 + 7) % 256) } 0 .. 299;
my $whole   = Crypt::Symmetric::Primitives::blake2b($message);

is($class->new->add($message)->digest, $whole, 'one add is the one-shot hash');
is($class->new->add->add('')->add($message)->digest, $whole, 'adding nothing changes nothing');

{
    my @differ;
    for my $cut (0 .. length $message) {
        my $got = $class->new->add(substr($message, 0, $cut))->add(substr $message, $cut)->digest;
        push @differ, $cut if $got ne $whole;
    }
    is_deeply(\@differ, [], 'every split of 300 bytes into two adds gives one digest');
}

for my $piece (1, 127, 128, 129) {
    my $hash = $class->new;
    $hash->add(substr $message, $_ * $piece, $piece) for 0 .. int(299 / $piece);
    is($hash->digest, $whole, "adds of $piece bytes at a time");
}

for my $length (0, 1, 127, 128, 129, 255, 256, 257) {
    my $data = substr(($message x 2), 0, $length);
    is($class->new->add(split //, $data)->digest, Crypt::Symmetric::Primitives::blake2b($data),
        "$length bytes a byte at a time");
}

{
    my $hash = $class->new(bytes => 32, key => 'k');
    is($hash->add('a', 'b', 'c'), $hash, 'add returns the object');
    is($hash->digest, Crypt::Symmetric::Primitives::blake2b('abc', 32, 'k'), 'several arguments are hashed in order');
    is($hash->digest, $hash->digest, 'digest can be asked twice');
    is($hash->hexdigest, unpack('H*', $hash->digest), 'hexdigest is the digest in hex');
    $hash->add('d');
    is($hash->digest, Crypt::Symmetric::Primitives::blake2b('abcd', 32, 'k'), 'more can be added after a digest');
    is(length $hash->digest, 32, 'the digest is the length asked for');
}

isnt($class->new(salt => 's')->digest, $class->new->digest, 'a salt changes the digest');
isnt($class->new(personal => 'p')->digest, $class->new->digest, 'a personalisation changes the digest');
isnt($class->new(personal => 'a')->digest, $class->new(personal => 'b')->digest,
    'two personalisations give two digests');
is($class->new(salt => "s\0\0")->digest, $class->new(salt => 's')->digest, 'a short salt is zero padded');

my @refusals = (
    [ sub { $class->new('bytes') },              qr/\ACrypt::Symmetric::Primitives::BLAKE2b->new takes name and value pairs/, 'an odd list' ],
    [ sub { $class->new(size => 32) },           qr/\ACrypt::Symmetric::Primitives::BLAKE2b->new does not know 'size'/,       'an unknown option' ],
    [ sub { $class->new(bytes => 0) },           qr/\Ablake2b gives 1 to 64 bytes/,                            'zero bytes' ],
    [ sub { $class->new(bytes => 65) },          qr/\Ablake2b gives 1 to 64 bytes/,                            '65 bytes' ],
    [ sub { $class->new(key => 'k' x 65) },      qr/\Aa blake2b key is at most 64 bytes/,                      'a 65 byte key' ],
    [ sub { $class->new(salt => 's' x 17) },     qr/\Aa blake2b salt is at most 16 bytes/,                     'a 17 byte salt' ],
    [ sub { $class->new(personal => 'p' x 17) }, qr/\Aa blake2b personalisation is at most 16 bytes/,          'a 17 byte personalisation' ],
    [ sub { $class->new->add("\x{263a}") },      qr/\AWide character/,                                         'a wide character' ],
    [ sub { Crypt::Symmetric::Primitives::BLAKE2b::add({}, 'x') },                      qr/\Anot a Crypt::Symmetric::Primitives::BLAKE2b object/, 'add on a plain hash' ],
    [ sub { Crypt::Symmetric::Primitives::BLAKE2b::digest(bless \(my $s = 'x'), $class) }, qr/\Anot a Crypt::Symmetric::Primitives::BLAKE2b object/, 'a forged object' ],
    [ sub { Crypt::Symmetric::Primitives::BLAKE2b::add(bless(\(my $s = 'x' x 248), $class), 'y') }, qr/\Anot a Crypt::Symmetric::Primitives::BLAKE2b object/, 'adding to a string of the right length blessed into the class' ],
    [ sub { $class->new->new },                 qr/\ACrypt::Symmetric::Primitives::BLAKE2b->new is called on the class/,     'new called on an object' ],
    [ sub { no warnings 'uninitialized'; Crypt::Symmetric::Primitives::BLAKE2b::new(undef) }, qr/\ACrypt::Symmetric::Primitives::BLAKE2b->new is called on the class/,   'new called on undef' ],
    [ sub { Crypt::Symmetric::Primitives::BLAKE2b::new('No::Such::Class') }, qr/\ACrypt::Symmetric::Primitives::BLAKE2b->new is called on the class/, 'new called on a class that is not this one' ],
    [ sub { $class->new(bytes => 32.5) },        qr/\ACrypt::Symmetric::Primitives::BLAKE2b->new: bytes is a whole number at /, 'a length with a fraction' ],
);
for my $case (@refusals) {
    my ($code, $pattern, $name) = @$case;
    my $lived = eval { $code->(); 1 };
    ok(!$lived, "$name is refused");
    like($@, $pattern, "$name says why");
}

{
    my $hash = $class->new;
    $hash->add('abc');
    eval { $hash->add('def', "\x{263a}") };
    is($hash->digest, Crypt::Symmetric::Primitives::blake2b('abc'), 'when one piece of several cannot be read none of them is added');
}

# A name given twice is taken as a hash would take it: the last one stands,
# whole, and is not laid over the one before.
is($class->new(salt => 'AAAAAAAAAAAAAAAA', salt => 'BB')->hexdigest, $class->new(salt => 'BB')->hexdigest,
    'of a salt given twice the last one stands');
is($class->new(personal => 'default-personal', personal => 'k1')->hexdigest, $class->new(personal => 'k1')->hexdigest,
    'and of a personalisation');
is($class->new(personal => 'pppp', personal => '')->hexdigest, $class->new->hexdigest,
    'where an empty one last is no personalisation');
is($class->new(key => 'one', key => 'two')->hexdigest, $class->new(key => 'two')->hexdigest, 'and of a key');
is($class->new(key => 'one', key => undef)->hexdigest, $class->new->hexdigest, 'where undef last is no key');

# The state of an object is not where Perl code can reach it.
{
    no warnings 'once';
    require Data::Dumper;
    my $key  = 'a key that must not be seen';
    my $hash = $class->new(key => $key);
    local $Data::Dumper::Useqq = 1;
    my $dump = Data::Dumper::Dumper($hash);
    unlike($dump, qr/a key that must/, 'a dump of a keyed object does not show the key');
    ok(!defined ${$hash}, 'and what the object refers to holds nothing');
    my $before = $hash->add('abc')->hexdigest;
    ${$hash} = 'x' x 300;
    is($hash->hexdigest, $before, 'writing to what it refers to does not change the hash');
    is($hash->add('def')->hexdigest, $class->new(key => $key)->add('abcdef')->hexdigest, 'and the object goes on working');

    my $literal = 'x';
    eval { Crypt::Symmetric::Primitives::BLAKE2b::digest(bless \(my $forged = $literal), $class) };
    undef $@;
    is($literal, 'x', 'a string blessed into the class is not written to when it goes');
}

# What is not an object of the class at all, each in a way of its own: no
# reference, a reference to a scalar that has never been more than a string,
# and a scalar blessed into the class that carries something hung on it by
# somebody else.
{
    my $not = qr/\Anot a Crypt::Symmetric::Primitives::BLAKE2b object at /;
    like(eval { Crypt::Symmetric::Primitives::BLAKE2b::digest('a string'); 1 } ? 'answered' : $@, $not,
        'a string is not an object');
    like(eval { Crypt::Symmetric::Primitives::BLAKE2b::add(\(my $plain = 'a string'), 'x'); 1 } ? 'answered' : $@, $not,
        'nor is a reference to one');
    my $marked = 'a string that has been searched';
    pos($marked) = 3;
    like(eval { Crypt::Symmetric::Primitives::BLAKE2b::hexdigest(bless \$marked, $class); 1 } ? 'answered' : $@, $not,
        'nor is a scalar of the class that holds something else of perl\'s own');
    is(pos($marked), 3, 'which is left as it was');

    # What another module hangs on a scalar for its own use is of the same
    # kind as what marks an object here, and is not taken for it.
    require Hash::Util::FieldHash;
    my $theirs = bless \(my $held = 'a string that another module keeps a number for'), $class;
    my $number = Hash::Util::FieldHash::id($theirs);
    like(eval { $theirs->digest; 1 } ? 'answered' : $@, $not,
        'nor is a scalar of the class that another module has hung something on');
    is(Hash::Util::FieldHash::id($theirs), $number, 'which that module still finds there');
}

SKIP: {
    skip 'this perl has no threads', 3 unless $Config::Config{useithreads} && eval { require threads; 1 };
    my $hash = $class->new(key => 'k')->add('abc');
    my $theirs = threads->create(sub { $hash->add('def')->hexdigest })->join;
    is($theirs, $class->new(key => 'k')->add('abcdef')->hexdigest, 'an object carried into a thread works there');
    is($hash->hexdigest, $class->new(key => 'k')->add('abc')->hexdigest, 'and what the thread added is not added here');
    is($hash->add('xyz')->hexdigest, $class->new(key => 'k')->add('abcxyz')->hexdigest, 'nor is the object here spoilt by the thread ending');
}

done_testing;
