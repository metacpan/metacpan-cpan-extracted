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
use Picture::Lock;
use Crypt::Symmetric::Primitives;

# Picture::Lock from another extension's C. A second extension, written as a
# stranger would write one, is built here against the header that
# ExtUtils::Configure points it at and against nothing else, loaded beside
# Picture::Lock, and made to call every member of the table. What each gives
# is held against what the Perl function of the same name gives.
#
# It is a separate compilation, so it is also what proves that the header
# and the table agree about where every member is.

$Picture::Lock::PASSWORD_MEMORY = 1024;
$Picture::Lock::PASSWORD_PASSES = 1;

sub said { my ($code) = @_; return eval { $code->(); 1 } ? 'no croak' : $@ }
sub shown { my ($value) = @_; return !defined $value ? 'undef' : ref $value ? lc(ref $value) . ' reference' : "'$value'" }

# ---- asking for the table ----------------------------------------------------

my $version = Picture::Lock::_abi_version();
is($version, 1, 'the table is at version 1');
my ($size) = said(sub { Picture::Lock::_abi_ptr($version, 4294967295) }) =~ /and this one is (\d+) at /;
ok($size, 'asked for a table longer than any, it says how long it is') or BAIL_OUT('the table gives no size');
my $pointer = ($size - 8) / 8;
is($pointer, $Config{ptrsize}, "which is its two numbers and eight pointers ($size bytes)");

my $at = Picture::Lock::_abi_ptr($version, $size);
ok($at != 0, 'asked for at its own version and size, it is given');
is(Picture::Lock::_abi_ptr($version, $size), $at, 'at the same address every time');
is(Picture::Lock::_abi_ptr(1, 8), $at, 'and at that address to one who asks for less of it');

my ($above, $longer) = ($version + 1, $size + 1);
like(said(sub { Picture::Lock::_abi_ptr($above, $size) }),
    qr/\APicture::Lock: version $above of the C interface was asked for and this is version $version at /,
    'a version one above its own is refused, and both numbers are named');
like(said(sub { Picture::Lock::_abi_ptr($version, $longer) }),
    qr/\APicture::Lock: a C interface table of $longer bytes was asked for and this one is $size at /,
    'a table one byte longer than its own is refused, and both numbers are named');
like(said(sub { Picture::Lock::_abi_ptr($above, $longer) }), qr/\APicture::Lock: version $above of the C interface /,
    'and where both are wrong it is the version that is named');
for my $bad (0, -1, 1.5, 'one', '', undef, [], 4294967296) {
    like(said(sub { Picture::Lock::_abi_ptr($bad, 8) }), qr/\A_abi_ptr: the version is a whole number from 1 to 4294967295 at /,
        'not a version to ask for: ' . shown($bad));
}
for my $bad (0, 7, -8, 8.5, 'eight', '', undef, {}, 4294967296) {
    like(said(sub { Picture::Lock::_abi_ptr(1, $bad) }), qr/\A_abi_ptr: the size is a whole number from 8 to 4294967295 at /,
        'not a size to ask for: ' . shown($bad));
}
like(said(sub { Picture::Lock::_abi_ptr(1) }), qr/\AUsage: Picture::Lock::_abi_ptr\(version, size\) at /, 'it takes two numbers');
like(said(sub { Picture::Lock::_abi_version(1) }), qr/\AUsage: Picture::Lock::_abi_version\(\) at /, 'and its version is asked for with none');

# ---- the header a consumer is given ------------------------------------------

my @errors = Picture::Lock::_errors();
my (%engine, %words, %E);
for my $i (0 .. @errors / 2 - 1) {
    my ($name, $words) = @errors[ 2 * $i, 2 * $i + 1 ];
    $engine{$name} = $i;
    $words{$i} = $words;
    (my $short = $name) =~ s/\APICLOCK_(?:E_)?//;
    $E{$short} = $i;
}

my $given = eval { require ExtUtils::Configure; ExtUtils::Configure->provider('Picture::Lock', no_sibling => 1) };
ok($given && $given->{from} eq 'record', 'Picture::Lock says where its header is, in the record ExtUtils::Configure reads')
    or BAIL_OUT('no record of Picture::Lock: ' . ($@ || 'none was found'));
my $installed = $given->{dir};
my $header = File::Spec->catfile($installed, 'piclock_abi.h');
ok(-f $header, 'and piclock_abi.h is beside it') or BAIL_OUT("no $header");
{
    my $record = do { open my $in, '<', File::Spec->catfile($installed, 'Configure.txt') or die "cannot read the record: $!"; local $/; <$in> };
    unlike($record, qr{[/\\]}, 'no path of the directory it was built in is handed on with it');
    is_deeply($given->{requires}, {}, 'and a consumer is sent on to no other dist for a header');
}
my $text = do { open my $in, '<', $header or die "cannot read $header: $!"; local $/; <$in> };
is_deeply([ $text =~ /^#\s*include\s+(\S+)/mg ], [ '<stddef.h>', '<stdint.h>' ],
    'the header stands alone: it includes nothing of perl\'s and nothing of the engine\'s');
my %number = $text =~ /^#define\s+(PICLOCK_ABI_\w+)\s+(\d+)\b/mg;
is($number{PICLOCK_ABI_VERSION}, $version, 'its version is the table\'s');
my @answers = sort grep { /\APICLOCK_ABI_(?:OK\z|E_)/ } keys %number;
is(scalar @answers, 14, 'it numbers fourteen answers');
is_deeply([ grep { (my $theirs = $_) =~ s/_ABI//; !defined $engine{$theirs} || $engine{$theirs} != $number{$_} } @answers ], [],
    'and each is the engine\'s number for the answer of that name');
is($number{PICLOCK_ABI_STORED_ROOM}, 302, 'the room a stored string needs is 301 characters and the byte that ends it');

# ---- a consumer, built as one would be built ---------------------------------

my $source = File::Spec->catdir(Cwd::abs_path($FindBin::Bin), 'abi-consumer');
ok(-f File::Spec->catfile($source, 'PiclockConsumer.xs') && -f File::Spec->catfile($source, 'Makefile.PL'),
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
for my $file ('Makefile.PL', 'PiclockConsumer.xs') {
    File::Copy::copy(File::Spec->catfile($source, $file), File::Spec->catfile($build, $file)) or die "cannot copy $file: $!";
}

my $log = '';
{
    # The consumer sees Picture::Lock as it would see it installed: through
    # the directories perl looks in, and no other way. A make that is
    # running this test must not hand its own flags to the one run here.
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
ok(eval { DynaLoader::bootstrap_inherit('PiclockConsumer', '0.01'); 1 }, 'and loads beside Picture::Lock, asking for the table as the header says to')
    or do { diag($@); done_testing; exit };

my @members = qw(picture_bytes picture_file password_generate password_validate password_needs_rehash password_rehash
    password_dummy error_message);

is_deeply([ PiclockConsumer::table() ], [ $version, $size, $version, $size ],
    'the table it was given is the one Picture::Lock has, and its header declares one of that version and that size');
is(PiclockConsumer::ask($version, $size), 1, 'asking again gives it the same table');
is(PiclockConsumer::ask(1, 8), 1, 'and so does asking for less');
like(said(sub { PiclockConsumer::ask($above, $size) }), qr/\APicture::Lock: version $above of the C interface was asked for and this is version $version at /,
    'a consumer that asks for a version one above is told so, with both numbers');
like(said(sub { PiclockConsumer::ask($version, $longer) }), qr/\APicture::Lock: a C interface table of $longer bytes was asked for and this one is $size at /,
    'and so is one whose header has a longer table');

# ---- which members a table of some size has ----------------------------------
{
    my @wrong;
    for my $held (0 .. 8) {
        my $whole = 8 + $held * $pointer;
        my @has = PiclockConsumer::has($whole);
        push @wrong, "a table of $whole bytes has @has" unless "@has" eq "@members[ 0 .. $held - 1 ]";
        next unless $held;
        @has = PiclockConsumer::has($whole - 1);
        push @wrong, 'a table of ' . ($whole - 1) . " bytes has @has" unless "@has" eq "@members[ 0 .. $held - 2 ]";
    }
    is_deeply(\@wrong, [], 'a table has a member when its size reaches the end of it and not a byte before, for each of the eight in their order');
}

# ---- a consumer compiled against a shorter table -----------------------------

my $png   = "\x89PNG\r\n\x1a\n" . pack('N a4 N N', 13, 'IHDR', 1920, 1080) . 'and the rest';
my $other = "\x89PNG\r\n\x1a\n" . pack('N a4 N N', 13, 'IHDR', 1920, 1080) . 'and another rest';
my @clicks = ([ 412, 96 ], [ 1310, 540 ], [ 88, 901 ], [ 960, 333 ], [ 1702, 77 ]);
my $clicks = '412,96 1310,540 88,901 960,333 1702,77';
{
    my ($declared, $code, $stored, $answer, $why) = PiclockConsumer::earlier($png, $clicks, 1024);
    is($declared, 8 + 4 * $pointer, 'a consumer whose header ended after the fourth member declares a shorter table');
    cmp_ok($declared, '<', $size, 'than the one there is');
    is($code, $E{OK}, 'and through that declaration alone it makes a stored string');
    is_deeply([ $answer, $why ], [ 1, $E{OK} ], 'and validates it');
    is(Picture::Lock::validate_password($stored, image_bytes => $png, clicks => \@clicks), 1, 'a string that the Perl function validates too');
}

# ---- what cannot be spelt from here ------------------------------------------
{
    my ($made, @wrong) = PiclockConsumer::misuse();
    is_deeply(\@wrong, [], 'every NULL where bytes are needed, every offer half made and every room a byte short is refused as the header says');
    cmp_ok($made, '>=', 61, "in $made calls");
}

# ---- a picture ----------------------------------------------------------------

my %picture = Picture::Lock::picture(image_bytes => $png);
my $hash    = $picture{image_hash};
my $dir     = File::Temp::tempdir(CLEANUP => 1);
{
    open my $out, '>:raw', "$dir/a.png" or die "cannot write $dir/a.png: $!";
    print {$out} $png;
    close $out;
}
is_deeply([ PiclockConsumer::picture_bytes($png) ], [ $E{OK}, $hash, 1920, 1080 ], 'picture_bytes gives the hash and the size that picture gives');
for my $none ('not a picture at all', '', "\0" x 300) {
    my %plain = Picture::Lock::picture(image_bytes => $none);
    is_deeply([ PiclockConsumer::picture_bytes($none) ], [ $E{IMAGE}, $plain{image_hash}, 0, 0 ],
        'bytes that are no picture still have their hash, and no size: ' . length($none) . ' of them');
}
is_deeply([ (PiclockConsumer::picture_file("$dir/a.png"))[ 0 .. 3 ] ], [ $E{OK}, $hash, 1920, 1080 ], 'picture_file gives the same for the file');
is_deeply({ Picture::Lock::picture(image => "$dir/a.png") }, \%picture, 'as picture does');
{
    my ($code, $none, $width, $height, $why) = PiclockConsumer::picture_file("$dir/none.png");
    open my $in, '<', "$dir/none.png";
    my $want = $! + 0;
    is_deeply([ $code, $none, $width, $height ], [ $E{FILE}, "\0" x 64, 0, 0 ], 'a file that is not there is a file that cannot be read, with no hash and no size');
    is($why, $want, 'and errno says what the system says of it');
    ($code, $none, $width, $height, $why) = PiclockConsumer::picture_file($dir);
    is_deeply([ $code, $none, $width, $height ], [ $E{FILE}, "\0" x 64, 0, 0 ], 'and so is a directory');
    ok($why != 0, 'with an errno of its own');
    Picture::Lock::_allocator_hook(0);
    ($code, $none, $width, $height) = PiclockConsumer::picture_file("$dir/a.png");
    Picture::Lock::_allocator_restore();
    is_deeply([ $code, $none, $width, $height ], [ $E{MEMORY}, "\0" x 64, 0, 0 ], 'a file that there is no memory to read leaves no hash and no size either');
}

# ---- a stored string ------------------------------------------------------------

my @picture = ($hash, 1920, 1080);
my @named   = (image_hash => $hash, width => 1920, height => 1080);
my $script  = join '', map { chr(($_ * 7 + 3) % 256) } 0 .. 399;
sub pinned {
    my ($code) = @_;
    Picture::Lock::_random_script($script);
    my @got = $code->();
    Picture::Lock::_random_fails(0);
    return @got;
}
# What a call costs: how many times the engine asked for memory, which is
# once for every derivation and for nothing else here.
sub counted {
    my ($code) = @_;
    Crypt::Symmetric::Primitives::_allocator_hook(-1);
    my @got = $code->();
    my $calls = Crypt::Symmetric::Primitives::_allocator_calls();
    Crypt::Symmetric::Primitives::_allocator_restore();
    return ($calls, @got);
}
sub starved {
    my ($code) = @_;
    Crypt::Symmetric::Primitives::_allocator_hook(0);
    my @got = eval { $code->() };
    my $died = $@;
    Crypt::Symmetric::Primitives::_allocator_restore();
    return @got ? @got : $died;
}

my ($perl) = pinned(sub { Picture::Lock::generate_password(@named, clicks => \@clicks, radius => 13, memory => 1024, passes => 1, lanes => 1) });
for my $given ([ 'numbers', \@clicks ], [ 'text', $clicks ]) {
    my ($code, $stored, $left) = pinned(sub { PiclockConsumer::generate(@picture, $given->[1], 13, 1024, 1, 1, 302) });
    is_deeply([ $code, $stored ], [ $E{OK}, $perl ], "password_generate, under the same salt, gives the string generate_password gives: clicks as $given->[0]");
    is($left, 'ended', 'ended with a zero byte that its length does not count, and nothing after it');
}
{
    my ($code, $stored) = pinned(sub { PiclockConsumer::generate(@picture, $clicks, undef, 1024, 1, 1, 302) });
    is($stored, $perl, 'with no radius named it takes the one the picture\'s size gives, as generate_password does');
    ($code, $stored) = PiclockConsumer::generate(@picture, $clicks, 13, 1024, 1, 1, 302);
    isnt($stored, $perl, 'made again it is another string, under another salt');
    is(Picture::Lock::validate_password($stored, @named, clicks => \@clicks), 1, 'which validate_password validates');
    ($code, $stored) = PiclockConsumer::generate(@picture, $clicks, undef, undef, 0, 0, 302);
    like($stored, qr/\A\$piclock\$v=1\$m=65536,t=3,p=1,r=13,n=5\$/, 'with no cost named it is made at 65536 KiB and 3 passes, whatever the Perl variables say');
    is(PiclockConsumer::needs_rehash($stored, undef, 0), 0, 'and against no cost named, that string needs no rehash');
    is(PiclockConsumer::needs_rehash($perl, undef, 0), 1, 'where one made at 1024 KiB does');
}

# What cannot be made. The Perl function croaks, and for the four a person
# can be the cause of it croaks with the words the answer has.
my @unmade = (
    [ 'text that is not clicks',           'CLICK_TEXT',    [ @picture, "$clicks ", 13, 1024, 1, 1, 302 ],             [ @named, clicks => "$clicks ", radius => 13 ] ],
    [ 'three clicks',                      'CLICK_COUNT',   [ @picture, [ @clicks[ 0 .. 2 ] ], 13, 1024, 1, 1, 302 ],  [ @named, clicks => [ @clicks[ 0 .. 2 ] ], radius => 13 ] ],
    [ 'seventeen clicks as text',          'CLICK_COUNT',   [ @picture, join(' ', ('7,7') x 17), 13, 1024, 1, 1, 302 ], [ @named, clicks => join(' ', ('7,7') x 17), radius => 13 ] ],
    [ 'forty clicks',                      'CLICK_COUNT',   [ @picture, [ (@clicks) x 8 ], 13, 1024, 1, 1, 302 ],      [ @named, clicks => [ (@clicks) x 8 ], radius => 13 ] ],
    [ 'a click off the picture',           'CLICK_OUTSIDE', [ @picture, [ [ 1920, 96 ], @clicks[ 1 .. 4 ] ], 13, 1024, 1, 1, 302 ], [ @named, clicks => [ [ 1920, 96 ], @clicks[ 1 .. 4 ] ], radius => 13 ] ],
    [ 'five clicks in one place',          'CLICK_PLACES',  [ @picture, [ ([ 412, 96 ]) x 5 ], 13, 1024, 1, 1, 302 ],  [ @named, clicks => [ ([ 412, 96 ]) x 5 ], radius => 13 ] ],
);
for my $case (@unmade) {
    my ($what, $want, $theirs, $ours) = @$case;
    my ($code, $stored, $left) = PiclockConsumer::generate(@$theirs);
    is_deeply([ $code, $stored, $left ], [ $E{$want}, undef, 'untouched' ], "nothing is made and nothing written: $what");
    like(said(sub { Picture::Lock::generate_password(@$ours) }), qr/\A\Q${\ PiclockConsumer::error_message($code) }\E at /,
        'and generate_password croaks with the words of that answer');
}
for my $case ([ 'a radius that is not one of the eleven', [ @picture, $clicks, 19, 1024, 1, 1, 302 ] ],
              [ 'a radius too wide for the picture',      [ @picture, $clicks, 121, 1024, 1, 1, 302 ] ],
              [ 'memory under what a password may ask',   [ @picture, $clicks, 13, 1023, 1, 1, 302 ] ],
              [ 'seventeen passes',                       [ @picture, $clicks, 13, 1024, 17, 1, 302 ] ],
              [ 'five lanes',                             [ @picture, $clicks, 13, 1024, 1, 5, 302 ] ],
              [ 'room one byte short',                    [ @picture, $clicks, 13, 1024, 1, 1, 301 ] ]) {
    is_deeply([ PiclockConsumer::generate(@{ $case->[1] }) ], [ $E{ARGUMENT}, undef, 'untouched' ], "the caller's mistake, and nothing written: $case->[0]");
}
is_deeply([ PiclockConsumer::generate(@picture, "$clicks ", 19, 1024, 1, 1, 302) ], [ $E{CLICK_TEXT}, undef, 'untouched' ],
    'text that is not clicks is told before a radius that is not one');
is_deeply([ PiclockConsumer::generate(@picture, [ @clicks[ 0 .. 2 ] ], 19, 1024, 1, 1, 302) ], [ $E{ARGUMENT}, undef, 'untouched' ],
    'and a radius that is not one before a number of clicks that is not one');
{
    Picture::Lock::_random_fails(1);
    my @dry = PiclockConsumer::generate(@picture, $clicks, 13, 1024, 1, 1, 302);
    Picture::Lock::_random_fails(0);
    is_deeply(\@dry, [ $E{RANDOM}, undef, 'untouched' ], 'no salt to draw is the machine\'s, and nothing is written');
    is_deeply([ starved(sub { PiclockConsumer::generate(@picture, $clicks, 13, 1024, 1, 1, 302) }) ], [ $E{MEMORY}, undef, 'untouched' ], 'and so is memory that cannot be had');
}

# ---- the clicks of a login --------------------------------------------------------

my $stored = $perl;
my $later  = '$piclock$v=2' . substr($stored, 12);
my $cheap  = '$piclock$v=1$m=1023' . substr($stored, 19);
my @logins = (
    [ 'the clicks as numbers',                        'OK',         $stored, @picture, \@clicks ],
    [ 'the clicks as text',                           'OK',         $stored, @picture, $clicks ],
    [ 'every click 13 pixels off',                    'OK',         $stored, @picture, [ map { [ $_->[0] + 13, $_->[1] - 13 ] } @clicks ] ],
    [ 'one click 14 pixels off',                      'UNLOCK',     $stored, @picture, [ [ 412, 110 ], @clicks[ 1 .. 4 ] ] ],
    [ 'the clicks in another order',                  'UNLOCK',     $stored, @picture, [ reverse @clicks ] ],
    [ 'four of the five clicks',                      'UNLOCK',     $stored, @picture, [ @clicks[ 0 .. 3 ] ] ],
    [ 'a click more, as text',                        'UNLOCK',     $stored, @picture, "$clicks 5,5" ],
    [ 'no clicks in the list',                        'UNLOCK',     $stored, @picture, [] ],
    [ 'forty clicks',                                 'UNLOCK',     $stored, @picture, [ (@clicks) x 8 ] ],
    [ 'forty clicks as text',                         'UNLOCK',     $stored, @picture, join(' ', ($clicks) x 8) ],
    [ 'another picture of the same size',             'UNLOCK',     $stored, { Picture::Lock::picture(image_bytes => $other) }->{image_hash}, 1920, 1080, \@clicks ],
    [ 'a picture too small for the squares of the string', 'UNLOCK', $stored, $hash, 431, 300, \@clicks ],
    [ 'a picture a pixel wider, which they fit along, and no taller', 'OK', $stored, $hash, 432, 300, \@clicks ],
    [ 'the same picture turned on its side',          'OK',         $stored, $hash, 300, 432, \@clicks ],
    [ 'text with a space after it',                   'CLICK_TEXT', $stored, @picture, "$clicks " ],
    [ 'empty text',                                   'CLICK_TEXT', $stored, @picture, '' ],
    [ 'text that is a word',                          'CLICK_TEXT', $stored, @picture, 'clicks' ],
    [ 'text with a leading zero',                     'CLICK_TEXT', $stored, @picture, '0412,96 1310,540 88,901 960,333 1702,77' ],
    [ 'no stored value',                              'FORMAT',     undef, @picture, \@clicks ],
    [ 'an empty stored value',                        'FORMAT',     '', @picture, \@clicks ],
    [ 'a stored value that is not one',               'FORMAT',     'not a stored string', @picture, \@clicks ],
    [ 'a stored value cut short',                     'FORMAT',     substr($stored, 0, -1), @picture, \@clicks ],
    [ 'a stored value and text that is not clicks',   'FORMAT',     'not a stored string', @picture, "$clicks " ],
    [ 'a stored value of a later version',            'VERSION',    $later, @picture, \@clicks ],
    [ 'a stored value that asks for too little',      'COST',       $cheap, @picture, \@clicks ],
);
for my $login (@logins) {
    my ($what, $want, $given, $image_hash, $width, $height, $offered) = @$login;
    my ($ours, $theirs) = (
        [ counted(sub { Picture::Lock::validate_password($given, image_hash => $image_hash, width => $width, height => $height, clicks => $offered) ? 1 : 0 }) ],
        [ counted(sub { PiclockConsumer::validate($given, $image_hash, $width, $height, $offered) }) ],
    );
    my $derived = $want =~ /\A(?:FORMAT|VERSION|COST)\z/ ? 0 : 1;
    is_deeply($theirs, [ $derived, $want eq 'OK' ? 1 : 0, $E{$want} ],
        "password_validate, $what: " . ($want eq 'OK' ? 'yes' : "no, and why is $want") . ', after ' . ($derived ? 'one derivation' : 'none'));
    is_deeply([ @{$theirs}[ 0, 1 ] ], $ours, 'which is what validate_password answers, at what it costs');
    is((PiclockConsumer::validate($given, $image_hash, $width, $height, $offered, 1))[0], $theirs->[1], 'and what it answers when it is not asked why');
}
is_deeply([ starved(sub { PiclockConsumer::validate($stored, @picture, \@clicks) }) ], [ 0, $E{MEMORY} ],
    'memory that cannot be had is no, and why is the machine\'s');
is_deeply([ starved(sub { PiclockConsumer::validate($stored, @picture, "$clicks ") }) ], [ 0, $E{MEMORY} ], 'whatever the clicks were');
like(starved(sub { Picture::Lock::validate_password($stored, @named, clicks => \@clicks) }), qr/\A1024 KiB of memory is needed and could not be had at /,
    'where validate_password croaks');

# ---- making a string again -----------------------------------------------------------

for my $want ([ 1024, 1 ], [ 2048, 1 ], [ 1024, 2 ], [ 65536, 3 ], [ 1048576, 16 ]) {
    is(PiclockConsumer::needs_rehash($stored, @$want), Picture::Lock::needs_rehash($stored, memory => $want->[0], passes => $want->[1]) ? 1 : 0,
        "password_needs_rehash answers as needs_rehash does: @$want wanted of a string at 1024 and 1");
}
is(PiclockConsumer::needs_rehash($stored, 4294967295, 1), 1, 'a cost above any a password may ask is above every string');
is(PiclockConsumer::needs_rehash($_->[1], 1024, 1), 1, "and $_->[0] needs a rehash, as it does there")
    for [ 'no stored value', undef ], [ 'a stored value that is not one', 'not a stored string' ], [ 'one of a later version', $later ];
is(Picture::Lock::needs_rehash($_), 1, 'needs_rehash: ' . shown($_)) for undef, 'not a stored string', $later;

my $edge = [ map { [ $_->[0] - 13, $_->[1] + 13 ] } @clicks ];
my ($again) = pinned(sub { Picture::Lock::rehash_password($stored, @named, clicks => $edge, memory => 2048, passes => 2, lanes => 1) });
for my $where ('apart', 'over itself') {
    my ($code, $new) = pinned(sub { PiclockConsumer::rehash($stored, @picture, $edge, 2048, 2, 1, $where) });
    is_deeply([ $code, $new ], [ $E{OK}, $again ], "password_rehash, under the same salt, gives the string rehash_password gives: written $where");
}
is((split /\$/, $again)[5], (split /\$/, $stored)[5], 'with the offsets the string had, though the clicks given were 13 pixels off');
like($again, qr/\A\$piclock\$v=1\$m=2048,t=2,p=1,r=13,n=5\$/, 'at the new cost');
for my $case ([ 'the wrong clicks',                 'UNLOCK',     $stored, [ reverse @clicks ], 2048, 2, 1 ],
              [ 'text that is not clicks',          'CLICK_TEXT', $stored, "$clicks ", 2048, 2, 1 ],
              [ 'a stored value that is not one',   'FORMAT',     'not a stored string', \@clicks, 2048, 2, 1 ],
              [ 'no stored value',                  'FORMAT',     undef, \@clicks, 2048, 2, 1 ],
              [ 'a stored value of a later version', 'VERSION',   $later, \@clicks, 2048, 2, 1 ],
              [ 'a new cost no password may ask',   'ARGUMENT',   $stored, \@clicks, 1048577, 2, 1 ],
              [ 'a new cost no password may ask and a stored value that is not one', 'ARGUMENT', 'not a stored string', \@clicks, 1048577, 2, 1 ]) {
    my ($what, $want, $given, $offered, @cost) = @$case;
    is_deeply([ PiclockConsumer::rehash($given, @picture, $offered, @cost, 'apart') ], [ $E{$want}, undef ], "no new string, and why is $want: $what");
    next if $want eq 'ARGUMENT';
    is(Picture::Lock::rehash_password($given, @named, clicks => $offered, memory => $cost[0], passes => $cost[1]), undef, 'where rehash_password gives undef');
}
{
    my @cost = map { (counted(sub { PiclockConsumer::rehash($stored, @picture, $_, 2048, 1, 1, 'apart') }))[0] } \@clicks, [ reverse @clicks ], "$clicks ";
    is_deeply(\@cost, [ 2, 1, 1 ], 'a rehash costs two derivations, and one when the clicks are wrong or are not clicks');
    Picture::Lock::_random_fails(1);
    my @dry = PiclockConsumer::rehash($stored, @picture, \@clicks, 2048, 1, 1, 'apart');
    Picture::Lock::_random_fails(0);
    is_deeply(\@dry, [ $E{RANDOM}, undef ], 'no salt to draw is the machine\'s');
    is_deeply([ starved(sub { PiclockConsumer::rehash($stored, @picture, \@clicks, 2048, 1, 1, 'apart') }) ], [ $E{MEMORY}, undef ], 'and so is memory that cannot be had');
}

# ---- the login of a person who does not exist ----------------------------------------

is_deeply([ counted(sub { PiclockConsumer::dummy(1024, 1, 1) }) ], [ 2, 0, $E{OK}, 0 ],
    'password_dummy answers no, asked why or not, after a derivation each time');
is_deeply([ counted(sub { Picture::Lock::dummy_validate(memory => 1024, passes => 1, lanes => 1) ? 1 : 0 }) ], [ 1, 0 ], 'as dummy_validate does');
is_deeply([ counted(sub { PiclockConsumer::dummy(1024, 17, 1) }) ], [ 0, 0, $E{ARGUMENT}, 0 ], 'a cost no password may ask is no as well, and why is the caller\'s');
is_deeply([ starved(sub { PiclockConsumer::dummy(1024, 1, 1) }) ], [ 0, $E{MEMORY}, 0 ], 'and memory that cannot be had is no, and why is the machine\'s');

{
    my $count = Picture::Lock::_error_count();
    is_deeply([ grep { PiclockConsumer::error_message($_) ne $words{$_} } 0 .. $count - 1 ], [], "error_message has the engine's words for each of its $count answers");
    is_deeply([ map { PiclockConsumer::error_message($_) } -1, $count, 100000 ], [ ('unknown error') x 3 ], 'and words of its own for a number that is none of them');
}

done_testing;
