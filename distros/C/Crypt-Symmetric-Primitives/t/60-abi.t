#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Config;
use Cwd ();
use File::Copy ();
use File::Spec;
use File::Temp ();
use FindBin ();
use Crypt::Symmetric::Primitives qw(:all);
use Crypt::Symmetric::Primitives::BLAKE2b;

# Crypt::Symmetric::Primitives from another extension's C. A second
# extension, written as a stranger would write one, is built here against the
# header that ExtUtils::Configure points it at and against nothing else, loaded
# beside Crypt::Symmetric::Primitives, and made to call every member of the
# table. What each gives is held against the vector files the other tests
# read, and against what the Perl function of the same name gives.
#
# It is a separate compilation, so it is also what proves that the header
# and the table agree about where every member is.

my $class = 'Crypt::Symmetric::Primitives::BLAKE2b';

sub said { my ($code) = @_; return eval { $code->(); 1 } ? 'no croak' : $@ }
sub shown { my ($value) = @_; return !defined $value ? 'undef' : ref $value ? lc(ref $value) . ' reference' : "'$value'" }
sub bytes { $_[0] eq '-' ? '' : pack 'H*', $_[0] }

# ---- asking for the table ----------------------------------------------------

my $version = Crypt::Symmetric::Primitives::_abi_version();
is($version, 1, 'the table is at version 1');
my ($size) = said(sub { Crypt::Symmetric::Primitives::_abi_ptr($version, 4294967295) }) =~ /and this one is (\d+) at /;
ok($size, 'asked for a table longer than any, it says how long it is') or BAIL_OUT('the table gives no size');
my $pointer = ($size - 8) / 13;
is($pointer, $Config{ptrsize}, "which is its two numbers and thirteen pointers ($size bytes)");

my $at = Crypt::Symmetric::Primitives::_abi_ptr($version, $size);
ok($at != 0, 'asked for at its own version and size, it is given');
is(Crypt::Symmetric::Primitives::_abi_ptr($version, $size), $at, 'at the same address every time');
is(Crypt::Symmetric::Primitives::_abi_ptr(1, 8), $at, 'and at that address to one who asks for less of it');
is(Crypt::Symmetric::Primitives::_abi_ptr(1, $size - 1), $at, 'or for a byte less');

my ($above, $longer) = ($version + 1, $size + 1);
like(said(sub { Crypt::Symmetric::Primitives::_abi_ptr($above, $size) }),
    qr/\ACrypt::Symmetric::Primitives: version $above of the C interface was asked for and this is version $version at /,
    'a version one above its own is refused, and both numbers are named');
like(said(sub { Crypt::Symmetric::Primitives::_abi_ptr($version, $longer) }),
    qr/\ACrypt::Symmetric::Primitives: a C interface table of $longer bytes was asked for and this one is $size at /,
    'a table one byte longer than its own is refused, and both numbers are named');
like(said(sub { Crypt::Symmetric::Primitives::_abi_ptr($above, $longer) }), qr/\ACrypt::Symmetric::Primitives: version $above of the C interface /,
    'and where both are wrong it is the version that is named');
for my $bad (0, -1, 1.5, 'one', '', undef, [], 4294967296) {
    like(said(sub { Crypt::Symmetric::Primitives::_abi_ptr($bad, 8) }), qr/\A_abi_ptr: the version is a whole number from 1 to 4294967295 at /,
        'not a version to ask for: ' . shown($bad));
}
for my $bad (0, 7, -8, 8.5, 'eight', '', undef, {}, 4294967296) {
    like(said(sub { Crypt::Symmetric::Primitives::_abi_ptr(1, $bad) }), qr/\A_abi_ptr: the size is a whole number from 8 to 4294967295 at /,
        'not a size to ask for: ' . shown($bad));
}
like(said(sub { Crypt::Symmetric::Primitives::_abi_ptr(1) }), qr/\AUsage: Crypt::Symmetric::Primitives::_abi_ptr\(version, size\) at /, 'it takes two numbers');
like(said(sub { Crypt::Symmetric::Primitives::_abi_version(1) }), qr/\AUsage: Crypt::Symmetric::Primitives::_abi_version\(\) at /, 'and its version is asked for with none');

# ---- the header a consumer is given ------------------------------------------

my @errors = Crypt::Symmetric::Primitives::_errors();
my (%engine, %words, %E);
for my $i (0 .. @errors / 2 - 1) {
    my ($name, $words) = @errors[ 2 * $i, 2 * $i + 1 ];
    $engine{$name} = $i;
    $words{$i} = $words;
    (my $short = $name) =~ s/\ASYMPRIM_(?:E_)?//;
    $E{$short} = $i;
}

my $given = eval { require ExtUtils::Configure; ExtUtils::Configure->provider('Crypt::Symmetric::Primitives', no_sibling => 1) };
ok($given && $given->{from} eq 'record', 'Crypt::Symmetric::Primitives says where its header is, in the record ExtUtils::Configure reads')
    or BAIL_OUT('no record of Crypt::Symmetric::Primitives: ' . ($@ || 'none was found'));
my $installed = $given->{dir};
my $header = File::Spec->catfile($installed, 'symprim_abi.h');
ok(-f $header, 'and symprim_abi.h is beside it') or BAIL_OUT("no $header");
{
    my $record = do { open my $in, '<', File::Spec->catfile($installed, 'Configure.txt') or die "cannot read the record: $!"; local $/; <$in> };
    unlike($record, qr{[/\\]}, 'no path of the directory it was built in is handed on with it');
}
my $text = do { open my $in, '<', $header or die "cannot read $header: $!"; local $/; <$in> };
is_deeply([ $text =~ /^#\s*include\s+(\S+)/mg ], [ '<stddef.h>', '<stdint.h>' ],
    'the header stands alone: it includes nothing of perl\'s and nothing of the engine\'s');
is_deeply([ grep { !/\ASYMPRIM_ABI_/ } $text =~ /^#\s*define\s+(\w+)/mg ], [], 'every name it defines begins SYMPRIM_ABI_');
is_deeply([ sort $text =~ /^\}\s*(\w+)\s*;/mg ], [ qw(symprim_abi symprim_abi_argon2 symprim_abi_blake2b) ], 'and its three types begin symprim_abi');
my %number = $text =~ /^#define\s+(SYMPRIM_ABI_\w+)\s+(\d+)\b/mg;
is($number{SYMPRIM_ABI_VERSION}, $version, 'its version is the table\'s');
my @answers = sort grep { /\ASYMPRIM_ABI_(?:OK\z|E_)/ } keys %number;
is(scalar @answers, 6, 'it numbers six answers');
is(scalar @answers, Crypt::Symmetric::Primitives::_error_count(), 'which is every answer the engine has');
is_deeply([ grep { (my $theirs = $_) =~ s/_ABI//; !defined $engine{$theirs} || $engine{$theirs} != $number{$_} } @answers ], [],
    'and each is the engine\'s number for the answer of that name');
is_deeply({ map { $_ => $number{"SYMPRIM_ABI_$_"} } qw(BLAKE2B_MAX BLAKE2B_SALT_BYTES BLAKE2B_PERSONAL_BYTES KEY_BYTES NONCE_BYTES TAG_BYTES) },
    { BLAKE2B_MAX => 64, BLAKE2B_SALT_BYTES => 16, BLAKE2B_PERSONAL_BYTES => 16, KEY_BYTES => 32, NONCE_BYTES => 24, TAG_BYTES => 16 },
    'with the six lengths a caller has to know');
like($text, qr/^\s*uint64_t\s+opaque\[28\];/m, 'and a hash state that is 28 words of 64 bits');

# ---- a consumer, built as one would be built ---------------------------------

my $source = File::Spec->catdir(Cwd::abs_path($FindBin::Bin), 'abi-consumer');
ok(-f File::Spec->catfile($source, 'SymprimConsumer.xs') && -f File::Spec->catfile($source, 'Makefile.PL'),
    'the consumer\'s two files are here') or BAIL_OUT("no consumer in $source");

sub in_path {
    my ($program) = @_;
    return 1 if File::Spec->file_name_is_absolute($program) && -e $program;
    my @suffix = ('', $^O eq 'MSWin32' ? split /;/, ($ENV{PATHEXT} || '.COM;.EXE;.BAT;.CMD') : ());
    for my $dir (File::Spec->path) {
        return 1 if grep { -f File::Spec->catfile($dir, "$program$_") } @suffix;
    }
    return 0;
}

my $why_not = !$Config{usedl}                                 ? 'this perl loads no extension at run time'
            : !$Config{make} || !in_path($Config{make})       ? 'there is no ' . ($Config{make} || 'make') . ' to build one with'
            : !eval { require ExtUtils::Configure; 1 }        ? 'ExtUtils::Configure is not here'
            :                                                   '';
if ($why_not) {
    diag("no consumer was built: $why_not");
    done_testing;
    exit;
}

# Built beside this file where that can be written to: what is built is
# loaded, and a temporary directory may be one that nothing can be loaded
# from. On Windows a loaded file cannot be removed, so there it is built
# where it does no harm to leave it.
my $build = $^O ne 'MSWin32' && $^O ne 'cygwin'
    && eval { File::Temp::tempdir('abi-build-XXXXXX', DIR => Cwd::abs_path($FindBin::Bin), CLEANUP => 1) }
    || File::Temp::tempdir(CLEANUP => 1);
for my $file ('Makefile.PL', 'SymprimConsumer.xs') {
    File::Copy::copy(File::Spec->catfile($source, $file), File::Spec->catfile($build, $file)) or die "cannot copy $file: $!";
}

my $log = '';
{
    # The consumer sees Crypt::Symmetric::Primitives as it would see it
    # installed: through the directories perl looks in, and no other way. A
    # make that is running this test must not hand its own flags to the one
    # run here.
    local %ENV = %ENV;
    delete @ENV{qw(MAKEFLAGS MFLAGS MAKELEVEL MAKEOVERRIDES)};
    $ENV{PERL5LIB} = join $Config{path_sep}, map { File::Spec->rel2abs($_) } grep { !ref && -d } @INC;
    $ENV{PERL_MM_USE_DEFAULT} = 1;
    my $back = Cwd::getcwd();
    chdir $build or die "cannot enter $build: $!";
    $log = `"$^X" Makefile.PL 2>&1`;
    $log .= `"$Config{make}" 2>&1` if $? == 0;
    my $status = $?;
    chdir $back or die "cannot return to $back: $!";
    is($status, 0, 'a consumer that is given only what ExtUtils::Configure gives it configures and builds') or do {
        diag($log);
        done_testing;
        exit;
    };
}
if ($ENV{RELEASE_TESTING}) {
    unlike($log, qr/warning:/i, 'without a warning from the compiler') or diag($log);
}

unshift @INC, File::Spec->catdir($build, 'blib', 'arch');
require DynaLoader;
ok(eval { DynaLoader::bootstrap_inherit('SymprimConsumer', '0.01'); 1 }, 'and loads beside Crypt::Symmetric::Primitives, asking for the table as the header says to')
    or do { diag($@); done_testing; exit };

my @members = qw(blake2b blake2b_init blake2b_update blake2b_final argon2id aead_seal aead_open
    random_bytes wipe equal lock_memory unlock_memory error_message);

is_deeply([ SymprimConsumer::table() ], [ $version, $size, $version, $size ],
    'the table it was given is the one Crypt::Symmetric::Primitives has, and its header declares one of that version and that size');
is(SymprimConsumer::ask($version, $size), 1, 'asking again gives it the same table');
is(SymprimConsumer::ask(1, 8), 1, 'and so does asking for less');
like(said(sub { SymprimConsumer::ask($above, $size) }), qr/\ACrypt::Symmetric::Primitives: version $above of the C interface was asked for and this is version $version at /,
    'a consumer that asks for a version one above is told so, with both numbers');
like(said(sub { SymprimConsumer::ask($version, $longer) }), qr/\ACrypt::Symmetric::Primitives: a C interface table of $longer bytes was asked for and this one is $size at /,
    'and so is one whose header has a longer table');
{
    my ($state, $its_pointer, $its_length) = SymprimConsumer::rooms();
    is($state, 28 * 8, 'the room its compiler gives a hash state is 28 words of 64 bits');
    is($size, 8 + 13 * $its_pointer, "and the table is two numbers and thirteen of its pointers, $its_pointer bytes each");
    diag("the table is $size bytes, a hash state $state, a pointer $its_pointer and a length $its_length");
}

# ---- which members a table of some size has ----------------------------------
{
    my @wrong;
    for my $held (0 .. 13) {
        my $whole = 8 + $held * $pointer;
        my @has = SymprimConsumer::has($whole);
        push @wrong, "a table of $whole bytes has @has" unless "@has" eq "@members[ 0 .. $held - 1 ]";
        next unless $held;
        @has = SymprimConsumer::has($whole - 1);
        push @wrong, 'a table of ' . ($whole - 1) . " bytes has @has" unless "@has" eq "@members[ 0 .. $held - 2 ]";
    }
    is_deeply(\@wrong, [], 'a table has a member when its size reaches the end of it and not a byte before, for each of the thirteen in their order');
}

# ---- a consumer compiled against a shorter table -----------------------------

my $message = join '', map { chr(($_ * 131 + 7) % 256) } 0 .. 999;
{
    my ($declared, $code, $whole, $pieces) = SymprimConsumer::earlier($message, 48);
    is($declared, 8 + 4 * $pointer, 'a consumer whose header ended after the fourth member declares a shorter table');
    cmp_ok($declared, '<', $size, 'than the one there is');
    is($code, $E{OK}, 'and through that declaration alone it hashes');
    is_deeply([ unpack('H*', $whole), unpack('H*', $pieces) ], [ (unpack 'H*', blake2b($message, 48)) x 2 ],
        'whole and in two pieces, to what blake2b gives');
}

# ---- what cannot be spelt from here ------------------------------------------
{
    my ($made, @wrong) = SymprimConsumer::misuse();
    is_deeply(\@wrong, [], 'every NULL where bytes are needed, every state that was never made and every length out of range is refused or left alone, as the header says');
    cmp_ok($made, '>=', 62, "in $made checks");
}

# ---- a hash --------------------------------------------------------------------

{
    open my $fh, '<', 't/data/blake2b.txt' or die "cannot read t/data/blake2b.txt: $!";
    my (%rows, @whole, @pieces, @salted, @classed);
    my $piece = 0;
    while (my $line = <$fh>) {
        chomp $line;
        next if $line =~ /^#/;
        my ($kind, @field) = split /\t/, $line;
        if ($kind eq 'hash') {
            my ($bytes, $key, $data, $want) = @field;
            $rows{hash}++;
            my @given = (bytes($data), $bytes, $key eq '-' ? undef : bytes($key));
            my ($code, $got, $left) = SymprimConsumer::blake2b(@given);
            push @whole, "line $." unless $code == $E{OK} && unpack('H*', $got) eq $want && $left ne 'written past its end';
            $piece = $piece % 257 + 1;
            ($code, $got, $left, my $state) = SymprimConsumer::blake2b_pieces($given[0], $piece, $bytes, $given[2], undef, undef);
            push @pieces, "line $. in pieces of $piece"
                unless $code == $E{OK} && unpack('H*', $got) eq $want && $left ne 'written past its end' && $state eq 'wiped';
        }
        elsif ($kind eq 'param') {
            my ($bytes, $key, $salt, $personal, $data, $want) = @field;
            $rows{param}++;
            my %option = (bytes => $bytes);
            $option{key}      = bytes($key)      if $key ne '-';
            $option{salt}     = bytes($salt)     if $salt ne '-';
            $option{personal} = bytes($personal) if $personal ne '-';
            my $theirs = $class->new(%option)->add(bytes($data))->digest;
            for my $cut (1, 7, 128, 129) {
                my ($code, $got, $left, $state) = SymprimConsumer::blake2b_pieces(bytes($data), $cut, $bytes, @option{qw(key salt personal)});
                push @salted, "line $. in pieces of $cut"
                    unless $code == $E{OK} && unpack('H*', $got) eq $want && $left ne 'written past its end' && $state eq 'wiped';
                push @classed, "line $. in pieces of $cut" unless defined $got && $got eq $theirs;
            }
        }
    }
    close $fh;
    is($rows{hash}, 2 + 256 + 256 + 36, 'the hash rows of the vector file are all there');
    is($rows{param}, 36, 'and its salt and personalisation rows');
    is_deeply(\@whole, [], 'blake2b gives every known answer of the file, keyed and unkeyed, at every length, and writes no byte more');
    is_deeply(\@pieces, [], 'a hash in pieces gives them too, each row cut to another length from 1 to 257, and leaves its state wiped');
    is_deeply(\@salted, [], 'with a salt and a personalisation it gives every answer of the file, in pieces of four lengths');
    is_deeply(\@classed, [], 'which is what the class gives from Perl');
}
{
    my ($key, $salt, $personal) = ('k' x 32, 'sixteen byte sal', 'for this purpose');
    my $want = $class->new(bytes => 48, key => $key, salt => $salt, personal => $personal)->add($message)->digest;
    my @differ = grep {
        my ($code, $got) = SymprimConsumer::blake2b_pieces($message, $_, 48, $key, $salt, $personal);
        $code != $E{OK} || $got ne $want;
    } 1 .. 257;
    is_deeply(\@differ, [], '1000 bytes in pieces of every length from 1 to 257, under a key, a salt and a personalisation, give what the class gives from Perl');
    @differ = grep {
        my ($code, $got) = SymprimConsumer::blake2b_pieces($message, $_, 64, undef, undef, undef);
        $code != $E{OK} || $got ne blake2b($message);
    } 1 .. 257;
    is_deeply(\@differ, [], 'and with none of the three, what blake2b gives');

    my ($code, $so_far, $whole) = SymprimConsumer::blake2b_forked($message, 400, 32);
    is_deeply([ $code, unpack('H*', $so_far), unpack('H*', $whole) ],
        [ $E{OK}, unpack('H*', blake2b(substr($message, 0, 400), 32)), unpack('H*', blake2b($message, 32)) ],
        'a state copied by assignment gives the hash so far, and the first goes on to the hash of the whole');

    for my $case ([ 'no bytes asked for', 'abc', 0, undef ], [ '65 bytes asked for', 'abc', 65, undef ], [ 'a key of 65 bytes', 'abc', 32, 'K' x 65 ]) {
        my ($what, @given) = @$case;
        is_deeply([ SymprimConsumer::blake2b(@given) ], [ $E{ARGUMENT}, undef, 'untouched' ], "blake2b refuses and writes nothing: $what");
        is_deeply([ SymprimConsumer::blake2b_pieces($given[0], 1, @given[ 1, 2 ], undef, undef) ], [ $E{ARGUMENT}, undef, 'untouched', 'untouched' ],
            'and so does blake2b_init, which writes nothing to the state either');
    }
}

# ---- a password hash -------------------------------------------------------------

sub starved {
    my ($code) = @_;
    Crypt::Symmetric::Primitives::_allocator_hook(0);
    my @got = eval { $code->() };
    my $died = $@;
    Crypt::Symmetric::Primitives::_allocator_restore();
    return @got ? @got : $died;
}

{
    open my $fh, '<', 't/data/argon2id.txt' or die "cannot read t/data/argon2id.txt: $!";
    my ($rows, @bad, @differ) = (0);
    while (my $line = <$fh>) {
        chomp $line;
        next if $line =~ /^#/;
        my ($memory, $passes, $lanes, $bytes, $password, $salt, $secret, $data, $want) = split /\t/, $line;
        $rows++;
        my ($code, $tag, $left) = SymprimConsumer::argon2id(bytes($password), bytes($salt),
            $secret eq '-' ? undef : bytes($secret), $data eq '-' ? undef : bytes($data), $memory, $passes, $lanes, $bytes);
        push @bad, "line $." unless $code == $E{OK} && unpack('H*', $tag) eq $want && $left ne 'written past its end';
        my %in = (password => bytes($password), salt => bytes($salt), memory => $memory, passes => $passes, lanes => $lanes, bytes => $bytes);
        $in{secret} = bytes($secret) if $secret ne '-';
        $in{data}   = bytes($data)   if $data ne '-';
        push @differ, "line $." unless defined $tag && $tag eq argon2id(%in);
    }
    close $fh;
    is($rows, 34, 'the rows of the Argon2id vector file are all there');
    is_deeply(\@bad, [], 'argon2id gives every tag of the file, that of RFC 9106 first, and writes no byte more');
    is_deeply(\@differ, [], 'which is what argon2id gives from Perl');

    is_deeply([ SymprimConsumer::argon2id('p', 'saltsal', undef, undef, 16, 1, 1, 32) ], [ $E{ARGUMENT}, undef, 'untouched' ],
        'a salt of seven bytes is the caller\'s mistake, and nothing is written');
    is_deeply([ SymprimConsumer::argon2id('p', 'saltsalt', undef, undef, 7, 1, 1, 32) ], [ $E{ARGUMENT}, undef, 'untouched' ], 'and so is less than 8 KiB of memory');
    is_deeply([ SymprimConsumer::argon2id('p', 'saltsalt', undef, undef, 16, 1, 1, 3) ], [ $E{ARGUMENT}, undef, 'untouched' ], 'and a tag of three bytes');
    is_deeply([ SymprimConsumer::argon2id('p', 'saltsalt', undef, undef, 16, 0, 1, 32) ], [ $E{ARGUMENT}, undef, 'untouched' ], 'and no passes');
    is_deeply([ SymprimConsumer::argon2id('p', 'saltsalt', undef, undef, 16, 1, 0, 32) ], [ $E{ARGUMENT}, undef, 'untouched' ], 'and no lanes');
    is_deeply([ starved(sub { SymprimConsumer::argon2id('p', 'saltsalt', undef, undef, 16, 1, 1, 32) }) ], [ $E{MEMORY}, undef, 'untouched' ],
        'memory that cannot be had is the machine\'s, and nothing is written');
    like(starved(sub { argon2id(password => 'p', salt => 'saltsalt', memory => 16, passes => 1) }), qr/\Aargon2id could not get 16 KiB of memory at /,
        'where argon2id croaks from Perl');
}

# ---- a seal ------------------------------------------------------------------------

{
    my $plain = "Ladies and Gentlemen of the class of '99: If I could offer you "
              . 'only one tip for the future, sunscreen would be it.';
    my $bound = pack 'H*', '50515253c0c1c2c3c4c5c6c7';
    my ($key, $nonce) = (pack('C*', 0x80 .. 0x9f), pack('C*', 0x40 .. 0x57));
    my ($code, $sealed) = SymprimConsumer::seal($key, $nonce, $plain, $bound);
    is_deeply([ $code, unpack('H*', $sealed // '') ], [ $E{OK},
        'bd6d179d3e83d43b9576579493c0e939572a1700252bfaccbed2902c21396cbb'
      . '731c7f1b0b4aa6440bf3a82f4eda7e39ae64c6708c54c216cb96b72e1213b452'
      . '2f8c9ba40db5d945b11b69b982c1bb9e3f3fac2bc369488f76b2383565d3fff9'
      . '21f9664c97637da9768812f615c68b13b52e'
      . 'c0875924c1c7987947deafd8780acf49' ],
        'aead_seal gives the XChaCha20-Poly1305 vector of draft-irtf-cfrg-xchacha appendix A.3.1');
    is_deeply([ (SymprimConsumer::open_sealed($key, $nonce, $sealed, $bound))[ 0, 1 ] ], [ $E{OK}, $plain ], 'and aead_open opens it');
}
{
    my ($key, $nonce) = ('k' x 32, 'n' x 24);
    for my $case ([ 'the plain text', 'bound to this' ], [ 'the plain text', undef ], [ '', 'bound to this' ], [ '', undef ], [ 'p' x 1000, 'b' x 77 ]) {
        my ($plain, $bound) = @$case;
        my $what   = length($plain) . ' bytes' . (defined $bound ? ' with ' . length($bound) . ' bound to them' : '');
        my $sealed = seal($key, $nonce, $plain, $bound);
        is_deeply([ SymprimConsumer::seal($key, $nonce, $plain, $bound) ], [ $E{OK}, $sealed ], "aead_seal gives what seal gives: $what");
        is_deeply([ (SymprimConsumer::open_sealed($key, $nonce, $sealed, $bound))[ 0, 1 ] ], [ $E{OK}, $plain ], 'and aead_open gives them back');
        my $changed = $sealed;
        substr($changed, -1, 1) ^= "\1";
        is_deeply([ SymprimConsumer::open_sealed($key, $nonce, $changed, $bound) ], [ $E{AUTH}, undef, 1 ], 'with a bit of the tag changed it does not open, and nothing was written');
        is(open_sealed($key, $nonce, $changed, $bound), undef, 'where open_sealed gives undef');
    }
    my $sealed = seal($key, $nonce, 'the plain text', 'bound to this');
    is((SymprimConsumer::open_sealed($key, $nonce, $sealed, 'bound to that'))[0], $E{AUTH}, 'nor does it open with other data bound to it');
    is((SymprimConsumer::open_sealed($key, 'm' x 24, $sealed, 'bound to this'))[0], $E{AUTH}, 'or under another nonce');
    is((SymprimConsumer::open_sealed('j' x 32, $nonce, $sealed, 'bound to this'))[0], $E{AUTH}, 'or another key');
}

# ---- what everything rests on -------------------------------------------------------------

{
    my ($code, $first)   = SymprimConsumer::random_bytes(32);
    my ($again, $second) = SymprimConsumer::random_bytes(32);
    is_deeply([ $code, $again ], [ $E{OK}, $E{OK} ], 'random_bytes draws');
    ok(substr($first, 0, 32) ne substr($second, 0, 32) && substr($first, 0, 32) ne "\xA5" x 32, 'bytes that are not the ones it was handed, nor the ones it drew before');
    is(substr($first, 32), "\xA5" x 32, 'and no more of them than it was asked for');
    Crypt::Symmetric::Primitives::_random_fails(1);
    my @dry  = SymprimConsumer::random_bytes(8);
    my @none = SymprimConsumer::random_bytes(0);
    Crypt::Symmetric::Primitives::_random_fails(0);
    is_deeply(\@dry, [ $E{RANDOM}, "\xA5" x 64 ], 'the source the Perl functions draw from is its source: made to give nothing, it is the machine\'s, and nothing was written');
    is($none[0], $E{OK}, 'though none can always be had');
    is((SymprimConsumer::random_bytes(8))[0], $E{OK}, 'and the source is back afterwards');
}
is(SymprimConsumer::wiped('a secret!', 8), "\0" x 8 . '!', 'wipe leaves zero bytes, as many as it was asked for');
is(SymprimConsumer::wiped('a secret!', 0), 'a secret!', 'and of none, leaves all of it');
is(SymprimConsumer::equal('the same', 'the same'), 1, 'equal says yes of two that are the same');
is(SymprimConsumer::equal('the same', 'the sama'), 0, 'and no where the last byte differs');
is(SymprimConsumer::equal('the same', 'The same'), 0, 'or the first');
is(SymprimConsumer::equal('', ''), 1, 'and yes of two that are empty');
{
    # Whether a system locks is its own to say, and it says so of the bytes
    # it is asked about: of a block the engine makes for itself it may say
    # otherwise. So the answer is held to what the header allows, and to the
    # answer for the same pages asked for from inside the first of them.
    my ($lock, $unlock, $lock_inside, $unlock_inside, $as_they_were) = SymprimConsumer::locked(4096);
    my $locks = $lock == $E{OK};
    ok($locks || $lock == $E{NOLOCK}, 'lock_memory answers that the bytes are locked or that the system will not lock them') or diag("it answered $lock");
    is($unlock, $locks ? $E{OK} : -1, $locks ? 'and unlock_memory lets go what it locked' : 'so there was nothing for unlock_memory to let go');
    is_deeply([ $lock_inside, $unlock_inside ], [ $lock, $unlock ], 'bytes that begin inside a page are answered for as those at its start are');
    is($as_they_were, 1, 'with the bytes as they were');
    is_deeply([ SymprimConsumer::locked(0) ], [ ($E{OK}) x 4, 1 ], 'no bytes are locked and let go whatever the machine does');
    diag('memory lock through the table: ' . ($locks ? 'yes' : 'no'));
}
{
    my $count = Crypt::Symmetric::Primitives::_error_count();
    is_deeply([ grep { SymprimConsumer::error_message($_) ne $words{$_} } 0 .. $count - 1 ], [], "error_message has the engine's words for each of its $count answers");
    is_deeply([ map { SymprimConsumer::error_message($_) } -1, $count, 100000 ], [ ('unknown error') x 3 ], 'and words of its own for a number that is none of them');
}

done_testing;
