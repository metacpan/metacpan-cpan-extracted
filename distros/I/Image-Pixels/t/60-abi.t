#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Config;
use Cwd ();
use Digest::SHA ();
use Errno ();
use File::Copy ();
use File::Spec;
use File::Temp ();
use FindBin ();
use Image::Pixels;

# Image::Pixels from another extension's C. A second extension, written as a
# stranger would write one, is built here against the header that
# ExtUtils::Configure points it at and against nothing else, loaded beside
# Image::Pixels, and made to call every member of the table. What each gives
# is held against the lists the Perl functions are held to, and against the
# Perl functions.
#
# It is a separate compilation, so it is also what proves that the header
# and the table agree about where every member is.

eval { alarm 900 };

sub said { my ($code) = @_; return eval { $code->(); 1 } ? 'no croak' : $@ }
sub shown { my ($value) = @_; return !defined $value ? 'undef' : ref $value ? lc(ref $value) . ' reference' : "'$value'" }

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

my @members = qw(decode decode_file free_pixels info inflate format_name error_message encode encode_file free_bytes
                 meta meta_file free_meta encode_meta encode_file_meta exif exif_turn);
my @kinds   = qw(unknown png jpeg gif bmp webp);
my %KIND    = map { $kinds[$_] => $_ } 0 .. $#kinds;

# ---- asking for the table ----------------------------------------------------

my $version = Image::Pixels::_abi_version();
is($version, 2, 'the table is at version 2');
my ($size) = said(sub { Image::Pixels::_abi_ptr($version, 4294967295) }) =~ /and this one is (\d+) at /;
ok($size, 'asked for a table longer than any, it says how long it is') or BAIL_OUT('the table gives no size');
my $pointer = ($size - 8) / @members;
is($pointer, $Config{ptrsize}, "which is its two numbers and seventeen pointers ($size bytes)");
is($size, $Config{ptrsize} == 8 ? 144 : 76, q{144 bytes where a pointer is 8 and 76 where it is 4}) if $Config{ptrsize} == 8 || $Config{ptrsize} == 4;

my $at = Image::Pixels::_abi_ptr($version, $size);
ok($at != 0, 'asked for at its own version and size, it is given');
is(Image::Pixels::_abi_ptr($version, $size), $at, 'at the same address every time');
is(Image::Pixels::_abi_ptr(1, 8), $at, 'and at that address to one who asks for less of it');
is(Image::Pixels::_abi_ptr(1, 8 + 7 * $pointer), $at, q{and to one that was built before the table grew, which asks for the seven members it had then});
is(Image::Pixels::_abi_ptr(1, 8 + 10 * $pointer), $at, q{and to one that was built at version 1, which asks for that version and the ten it had});

my ($above, $longer) = ($version + 1, $size + 1);
like(said(sub { Image::Pixels::_abi_ptr($above, $size) }),
    qr/\AImage::Pixels: version $above of the C interface was asked for and this is version $version at /,
    'a version one above its own is refused, and both numbers are named');
like(said(sub { Image::Pixels::_abi_ptr($version, $longer) }),
    qr/\AImage::Pixels: a C interface table of $longer bytes was asked for and this one is $size at /,
    'a table one byte longer than its own is refused, and both numbers are named');
like(said(sub { Image::Pixels::_abi_ptr($above, $longer) }), qr/\AImage::Pixels: version $above of the C interface /,
    'and where both are wrong it is the version that is named');
for my $bad (0, -1, 1.5, 'one', '', undef, [], 4294967296) {
    like(said(sub { Image::Pixels::_abi_ptr($bad, 8) }), qr/\A_abi_ptr: the version is a whole number from 1 to 4294967295 at /,
        'not a version to ask for: ' . shown($bad));
}
for my $bad (0, 7, -8, 8.5, 'eight', '', undef, {}, 4294967296) {
    like(said(sub { Image::Pixels::_abi_ptr(1, $bad) }), qr/\A_abi_ptr: the size is a whole number from 8 to 4294967295 at /,
        'not a size to ask for: ' . shown($bad));
}
like(said(sub { Image::Pixels::_abi_ptr(1) }), qr/\AUsage: Image::Pixels::_abi_ptr\(version, size\) at /, 'it takes two numbers');
like(said(sub { Image::Pixels::_abi_version(1) }), qr/\AUsage: Image::Pixels::_abi_version\(\) at /, 'and its version is asked for with none');

# ---- the header a consumer is given ------------------------------------------

my @errors = Image::Pixels::_errors();
my (%engine, %words, %E);
for my $i (0 .. @errors / 2 - 1) {
    my ($name, $words) = @errors[ 2 * $i, 2 * $i + 1 ];
    $engine{$name} = $i;
    $words{$i} = $words;
    (my $short = $name) =~ s/\AIMGPIX_(?:E_)?//;
    $E{$short} = $i;
}

my $given = eval { require ExtUtils::Configure; ExtUtils::Configure->provider('Image::Pixels', no_sibling => 1) };
ok($given && $given->{from} eq 'record', 'Image::Pixels says where its header is, in the record ExtUtils::Configure reads')
    or BAIL_OUT('no record of Image::Pixels: ' . ($@ || 'none was found'));
my $header = File::Spec->catfile($given->{dir}, 'imgpix_abi.h');
ok(-f $header, 'and imgpix_abi.h is beside it') or BAIL_OUT("no $header");
unlike(slurp(File::Spec->catfile($given->{dir}, 'Configure.txt')), qr{[/\\]}, 'no path of the directory it was built in is handed on with it');
my $text = slurp($header);
is_deeply([ $text =~ /^#\s*include\s+(\S+)/mg ], [ '<stddef.h>', '<stdint.h>' ],
    'the header stands alone: it includes nothing of perl\'s and nothing of the engine\'s');
my %number = $text =~ /^#define\s+(IMGPIX_ABI_\w+)\s+(\d+)\b/mg;
is($number{IMGPIX_ABI_VERSION}, $version, 'its version is the table\'s');
my @answers = sort grep { /\AIMGPIX_ABI_(?:OK\z|E_)/ } keys %number;
is(scalar @answers, 6, 'it numbers six answers');
is_deeply([ grep { (my $theirs = $_) =~ s/_ABI//; !defined $engine{$theirs} || $engine{$theirs} != $number{$_} } @answers ], [],
    'and each is the engine\'s number for the answer of that name');
is_deeply({ map { $_ => $number{ 'IMGPIX_ABI_' . uc } } @kinds }, \%KIND, 'it numbers the six kinds a picture can be taken for, unknown among them, from nought');
is_deeply([ sort keys %number ], [ sort q{IMGPIX_ABI_VERSION}, @answers, (map { q{IMGPIX_ABI_} . uc } @kinds), qw(IMGPIX_ABI_HOW_COLOUR_FULL IMGPIX_ABI_HOW_OVER IMGPIX_ABI_HOW_FITTING) ],
    q{and it spells no other number: a version, six answers, six kinds and the three flags of how a picture is written});
is(join(q{ }, @number{qw(IMGPIX_ABI_HOW_COLOUR_FULL IMGPIX_ABI_HOW_OVER IMGPIX_ABI_HOW_FITTING)}), q{1 2 4}, q{the flags are a bit each});
like($text, qr/^#define\s+IMGPIX_ABI_MOST\s+\(UINT64_C\(1\) << 26\)\s*$/m, 'the most pixels it offers is 2 to the 26th');
{
    my ($table) = $text =~ /^typedef struct imgpix_abi \{\n(.*?)^\} imgpix_abi;/ms;
    ok(defined $table, 'the table is declared in it') or BAIL_OUT('no table in the header');
    is_deeply([ $table =~ /\(\*(\w+)\)\(/g ], \@members, q{with seventeen members, in the order they were added});
    is(scalar(() = $table =~ /---- version \d+ ----/g), 2, 'under the two versions that brought them');
    like($table, qr/\A\s*uint32_t abi_version;[^\n]*\n\s*uint32_t size;/, 'after its version and its size');
}

# ---- a consumer, built as one would be built ---------------------------------

my $source = File::Spec->catdir(Cwd::abs_path($FindBin::Bin), 'abi-consumer');
ok(-f File::Spec->catfile($source, 'ImgpixConsumer.xs') && -f File::Spec->catfile($source, 'Makefile.PL'),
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
for my $file ('Makefile.PL', 'ImgpixConsumer.xs') {
    File::Copy::copy(File::Spec->catfile($source, $file), File::Spec->catfile($build, $file)) or die "cannot copy $file: $!";
}

my $log = '';
{
    # The consumer sees Image::Pixels as it would see it installed: through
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
ok(eval { DynaLoader::bootstrap_inherit('ImgpixConsumer', '0.01'); 1 }, 'and loads beside Image::Pixels, asking for the table as the header says to')
    or do { diag($@); done_testing; exit };

is_deeply([ ImgpixConsumer::table() ], [ $version, $size, $version, $size ],
    'the table it was given is the one Image::Pixels has, and its header declares one of that version and that size');
is(ImgpixConsumer::ask($version, $size), 1, 'asking again gives it the same table');
is(ImgpixConsumer::ask(1, 8), 1, 'and so does asking for less');
like(said(sub { ImgpixConsumer::ask($above, $size) }), qr/\AImage::Pixels: version $above of the C interface was asked for and this is version $version at /,
    'a consumer that asks for a version one above is told so, with both numbers');
like(said(sub { ImgpixConsumer::ask($version, $longer) }), qr/\AImage::Pixels: a C interface table of $longer bytes was asked for and this one is $size at /,
    'and so is one whose header has a longer table');

# ---- what the header's numbers and structures are to a compiler ----------------
{
    # A consumer names every number the header spells. One that was written
    # before the header was given a number does not name it, and the number is
    # then listed here: t/61-abi-before.t has such a consumer and such a list.
    my @since = ();
    my %compiled = ImgpixConsumer::numbers();
    my $most = delete $compiled{IMGPIX_ABI_MOST};
    my %then = %number;
    delete @then{@since};
    is_deeply(\%compiled, \%then, 'every number the header spelled when the consumer was written is that number to the compiler that built it');
    is_deeply([ sort grep { !exists $compiled{$_} } keys %number ], \@since, q{and there is none that the header has and the consumer does not name});
    is($most, 67108864, 'and the most pixels it offers is 67,108,864');

    my ($pixels, $width_at, $height_at, $rgba_at, $format_at, $info, @info_at) = ImgpixConsumer::sizes();
    my $earlier = pop @info_at;
    is_deeply([ $width_at, $height_at, $rgba_at, $format_at ], [ 0, 4, 8, 8 + $pointer ],
        'a picture is its width, its height, where its pixels are and its kind, in that order');
    is($pixels, $pointer == 8 ? 24 : 16, 'in 24 bytes where a pointer is 8 and 16 where it is 4') if $pointer == 8 || $pointer == 4;
    is_deeply([ $info, @info_at ], [ 16, 0, 4, 8, 12 ], 'and what a file says of itself is four numbers of four bytes: its kind, its width, its height and how it is turned');
    is($earlier, 8 + 3 * $pointer, 'a table that ends after its third member is that much shorter');
}

# ---- which members a table of some size has ----------------------------------
{
    my @wrong;
    for my $held (0 .. @members) {
        my $whole = 8 + $held * $pointer;
        my @has = ImgpixConsumer::has($whole);
        push @wrong, "a table of $whole bytes has @has" unless "@has" eq "@members[ 0 .. $held - 1 ]";
        next unless $held;
        @has = ImgpixConsumer::has($whole - 1);
        push @wrong, 'a table of ' . ($whole - 1) . " bytes has @has" unless "@has" eq "@members[ 0 .. $held - 2 ]";
    }
    is_deeply(\@wrong, [], 'a table has a member when its size reaches the end of it and not a byte before, for each of the seventeen in their order');
}

# ---- the pictures -------------------------------------------------------------

my $dir = 't/data/pictures';
my (@pictures, %first);
{
    open my $list, '<', "$dir/manifest.txt" or die "cannot read $dir/manifest.txt: $!";
    while (my $line = <$list>) {
        next if $line =~ /^#/;
        chomp $line;
        my ($name, $kind, $verdict, $wide, $high, $digest) = split / /, $line;
        my $picture = { name => $name, kind => $kind, drawn => $verdict eq 'drawn', wide => $wide, high => $high,
                        digest => $digest, bytes => slurp("$dir/$name") };
        push @pictures, $picture;
        $first{$kind} //= $picture if $picture->{drawn};
    }
    close $list;
}
is(scalar @pictures, 213, 'the 213 pictures the decoders are held to');
is(join(' ', sort keys %first), 'bmp gif jpeg png webp', 'of the five kinds');

my $nothing_left = '0 0 null 0';

# What a member gave, in a line: its answer, the kind, the sides, and the
# digest of the pixels or that there were none. Then what the structure held
# once the pixels were given back.
sub line {
    my ($code, $format, $width, $height, $rgba, $left) = @_;
    return join ' ', $code, $format, $width, $height, defined $rgba ? (length($rgba), Digest::SHA::sha256_hex($rgba)) : 'none', "left $left";
}

# ---- a consumer compiled against a shorter table -----------------------------
{
    my $picture = $first{png};
    my ($declared, $code, $width, $height, $rgba) = ImgpixConsumer::earlier($picture->{bytes});
    is($declared, 8 + 3 * $pointer, 'a consumer whose header ended after the third member declares a shorter table');
    cmp_ok($declared, '<', $size, 'than the one there is');
    is(join(' ', $code, $width, $height, Digest::SHA::sha256_hex($rgba // '')), join(' ', $E{OK}, @{$picture}{qw(wide high digest)}),
        'and through that declaration alone it draws a picture and gives it back');
}

# ---- what cannot be spelt from here ------------------------------------------

my $abc     = "\x78\x01\x01\x03\x00\xFC\xFFabc\x02\x4D\x01\x27";
my $nothing = "\x78\xDA\x03\x00\x00\x00\x00\x01";
my $begun   = "\xFF\xD8\xFF and then nothing that a JPEG goes on with";
my $scratch = File::Temp::tempdir(CLEANUP => 1);
my $absent  = File::Spec->catfile($scratch, 'no-such-picture.png');
{
    my @wrong = ImgpixConsumer::misuse($first{png}{bytes}, $begun, $abc, $nothing, $absent);
    my $made  = pop @wrong;
    is_deeply(\@wrong, [], 'every NULL where bytes or a structure are needed is refused as the header says, and what each refusal leaves is what it says');
    is($made, 64, "in $made checks made where no value from Perl can reach");
    ok(!-e $absent, 'and none of them made a file where it was told to write one and refused');
}

# ---- decode --------------------------------------------------------------------
{
    my (@wrong, @from_file, @exact, @fewer, @named);
    for my $picture (@pictures) {
        my ($name, $bytes) = @$picture{qw(name bytes)};
        my $kind  = $KIND{ $picture->{kind} };
        my $count = $picture->{drawn} ? $picture->{wide} * $picture->{high} : 0;
        my $want  = $picture->{drawn}
            ? join(' ', $E{OK}, $kind, $picture->{wide}, $picture->{high}, $count * 4, $picture->{digest}, "left $nothing_left")
            : join(' ', $E{IMAGE}, $kind, 0, 0, 'none', "left $nothing_left");

        my @got = ImgpixConsumer::decode($bytes, undef);
        push @wrong, "$name: " . line(@got) if line(@got) ne $want;
        push @named, "$name: " . ImgpixConsumer::format_name($got[1]) if ImgpixConsumer::format_name($got[1]) ne $picture->{kind};

        my @file = ImgpixConsumer::decode_file("$dir/$name", undef);
        my $why  = pop @file;
        push @from_file, "$name: " . line(@file) . ", why $why" if line(@file) ne $want || $why != 0;

        next unless $picture->{drawn};
        @got = ImgpixConsumer::decode($bytes, $count);
        push @exact, "$name: " . line(@got) if line(@got) ne $want;
        @got = ImgpixConsumer::decode($bytes, $count - 1);
        push @fewer, "$name: " . line(@got) if line(@got) ne join(' ', $E{MEMORY}, $kind, 0, 0, 'none', "left $nothing_left");
    }
    is_deeply(\@wrong, [], 'decode draws every picture of the list as the list says, kind and size and pixels, and refuses the eight it says are refused with their kind still said');
    is_deeply(\@named, [], 'and format_name has the list\'s word for the kind of every one');
    is_deeply(\@from_file, [], 'decode_file gives the same for the file of every one, with no reason of the system\'s to give');
    is_deeply(\@exact, [], 'each is drawn when exactly its pixels are allowed');
    is_deeply(\@fewer, [], 'and with one fewer is too many, with no pixels left and its kind still said');
}

{
    # What the Perl function gives is what the member gives.
    my @differ;
    for my $kind (sort keys %first) {
        my $picture = $first{$kind};
        my $perl = Image::Pixels::decode($picture->{bytes});
        my ($code, $format, $width, $height, $rgba) = ImgpixConsumer::decode($picture->{bytes}, undef);
        push @differ, $picture->{name}
            unless $code == $E{OK} && $kinds[$format] eq $perl->{format} && $width == $perl->{width} && $height == $perl->{height} && $rgba eq $perl->{rgba};
    }
    is_deeply(\@differ, [], 'a picture of each kind is to decode from C what it is to decode from Perl');
    is(line(ImgpixConsumer::decode('not a picture', undef)), join(' ', $E{IMAGE}, $KIND{unknown}, 0, 0, 'none', "left $nothing_left"),
        'what is no picture is none, of no kind');
    is(line(ImgpixConsumer::decode('', undef)), join(' ', $E{IMAGE}, $KIND{unknown}, 0, 0, 'none', "left $nothing_left"), 'nor are no bytes at all');
    is(line(ImgpixConsumer::decode($first{gif}{bytes}, 0)), join(' ', $E{MEMORY}, $KIND{gif}, 0, 0, 'none', "left $nothing_left"),
        'and a picture with leave for no pixels is too many');
}

# ---- decode_file ---------------------------------------------------------------
{
    my @got = ImgpixConsumer::decode_file($absent, undef);
    my $why = pop @got;
    is(line(@got), join(' ', $E{FILE}, $KIND{unknown}, 0, 0, 'none', "left $nothing_left"), 'a file that is not there is a file that could not be read, of no kind');
    is($why, Errno::ENOENT, 'and the system\'s number for that is written where the caller said');
    is(ImgpixConsumer::error_message($got[0]), 'the file could not be read', 'the words for that answer are the engine\'s');
  SKIP: {
        skip 'this system cannot tell a file from what is not one', 2 unless Image::Pixels::_tells_files();
        @got = ImgpixConsumer::decode_file($scratch, undef);
        $why = pop @got;
        is(line(@got), join(' ', $E{FILE}, $KIND{unknown}, 0, 0, 'none', "left $nothing_left"), 'a directory could not be read either');
        is($why, Errno::EISDIR, 'for the reason that it is one');
    }
    my $picture = $first{jpeg};
    @got = ImgpixConsumer::decode_file("$dir/$picture->{name}", $picture->{wide} * $picture->{high} - 1);
    $why = pop @got;
    is(line(@got), join(' ', $E{MEMORY}, $KIND{jpeg}, 0, 0, 'none', "left $nothing_left"), 'a file with more pixels than are allowed is too many, and is still called what it is');
    is($why, 0, 'which is no reason of the system\'s');
    my $words = File::Spec->catfile($scratch, 'words.txt');
    { open my $out, '>:raw', $words or die "cannot write $words: $!"; print {$out} "not a picture\n"; close $out or die "cannot write $words: $!" }
    @got = ImgpixConsumer::decode_file($words, undef);
    $why = pop @got;
    is(line(@got) . " why $why", join(' ', $E{IMAGE}, $KIND{unknown}, 0, 0, 'none', "left $nothing_left", 'why 0'), 'a file of words is read and is no picture, which is no reason of the system\'s either');
}

# ---- whose memory the pixels are ------------------------------------------------
{
    my $picture = $first{png};
    my $perl    = Image::Pixels::decode($picture->{bytes});
    Image::Pixels::_allocator_hook(-1);
    my ($code, $bytes) = ImgpixConsumer::hold($picture->{bytes});
    my $held = Image::Pixels::_allocator_live();
    is($code, $E{OK}, 'a consumer that keeps the pixels it was given');
    is($bytes, length $perl->{rgba}, 'has that many bytes of them');
    is($held, 1, 'in memory that is this module\'s, and is still held: one piece of it');
    is(ImgpixConsumer::held(), $perl->{rgba}, 'which are the pixels, long after the bytes they came from were let go');
    is(ImgpixConsumer::let_go(), $nothing_left, 'given back, they leave a structure with nothing in it');
    is(Image::Pixels::_allocator_live(), 0, 'and the memory is this module\'s again');
    is(ImgpixConsumer::let_go(), $nothing_left, 'and given back a second time, nothing happens');
    is(Image::Pixels::_allocator_live(), 0, 'to the memory either');
    Image::Pixels::_allocator_restore();
}

# ---- memory that runs out ---------------------------------------------------------
{
    my (@wrong, @held, $ran_out);
    for my $kind (sort keys %first) {
        my $picture = $first{$kind};
        # The allocator that fails leaves the system's number for no memory
        # behind it. That is no reason a file could not be read, and why says
        # so by being 0.
        my $why = 0;
        for my $way ([ decode => sub { ImgpixConsumer::decode($picture->{bytes}, undef) } ],
                     [ decode_file => sub { my @got = ImgpixConsumer::decode_file("$dir/$picture->{name}", undef); $why = pop @got; @got } ]) {
            my ($name, $call) = @$way;
            Image::Pixels::_allocator_hook(-1);
            my $whole = line($call->());
            my ($calls, $live) = (Image::Pixels::_allocator_calls(), Image::Pixels::_allocator_live());
            Image::Pixels::_allocator_restore();
            push @held, "$picture->{name} by $name, read whole: $live" if $live != 0;
            for my $room (0 .. $calls - 1) {
                Image::Pixels::_allocator_hook($room);
                my @got  = $call->();
                my $left = Image::Pixels::_allocator_live();
                Image::Pixels::_allocator_restore();
                $ran_out++;
                # Bytes are told apart before anything is asked for, so they
                # are of their kind however soon memory runs out. A file that
                # there was no room to read is of no kind yet.
                my $kind_fits = $got[1] == $KIND{$kind} || ($name eq 'decode_file' && $got[1] == $KIND{unknown});
                push @wrong, "$picture->{name} by $name after $room: " . line(@got) . " why $why"
                    unless $kind_fits && $why == 0 && line(@got) eq join(q{ }, $E{MEMORY}, $got[1], 0, 0, q{none}, "left $nothing_left");
                push @held, "$picture->{name} by $name after $room: $left" if $left != 0;
            }
            Image::Pixels::_allocator_hook($calls);
            my $again = line($call->());
            Image::Pixels::_allocator_restore();
            push @wrong, "$picture->{name} by $name with memory for all $calls: $again" if $again ne $whole;
        }
    }
    is_deeply(\@wrong, [], "a picture of each kind, asked for from C with memory that ran out $ran_out times, is answered each time that there was none, with nothing in the structure and no reason of the system's");
    is_deeply(\@held, [], 'and each time nothing is left held');
    cmp_ok($ran_out, '>=', 20, 'which is often enough to have been tried');
}

# ---- info ------------------------------------------------------------------------
{
    my $images = 't/data/images';
    my (@wrong, @perl, $files, $sized);
    open my $list, '<', "$images/manifest.txt" or die "cannot read $images/manifest.txt: $!";
    while (my $line = <$list>) {
        chomp $line;
        next if $line =~ /^#/ || $line eq '';
        my ($name, $origin, $format, $read, $width, $height, $turned) = split /\t/, $line;
        my $bytes = slurp("$images/$name");
        my @got   = ImgpixConsumer::info($bytes);
        $files++;
        $sized++ if $read eq 'yes';
        # A file with no size is still of the kind it looked like, which the
        # Perl function does not say and this does.
        my @want = $read eq 'yes' ? ($E{OK}, $KIND{$format}, $width, $height, $turned) : ($E{IMAGE}, $KIND{$format}, 0, 0, 0);
        push @wrong, "$name: @got" if "@got" ne "@want";
        my $about = Image::Pixels::info($bytes);
        push @perl, $name if defined $about ? "@got" ne join(' ', $E{OK}, $KIND{ $about->{format} }, @{$about}{qw(width height turned)}) : $got[0] != $E{IMAGE};
    }
    close $list;
    is($files, 261, 'the 261 files the size reader is held to');
    is_deeply(\@wrong, [], "info from C gives of each what its list says: a size for $sized of them, and for the rest no size and the kind they looked like");
    is_deeply(\@perl, [], 'which is what info from Perl gives of each, where that gives anything');

    my @differ;
    for my $picture (@pictures) {
        my @got = ImgpixConsumer::info($picture->{bytes});
        push @differ, "$picture->{name}: @got" unless $got[0] == $E{OK} && $got[1] == $KIND{ $picture->{kind} }
            && (!$picture->{drawn} || ($got[2] == $picture->{wide} && $got[3] == $picture->{high}));
    }
    is_deeply(\@differ, [], 'and of every one of the 213 pictures it names the kind decode takes it for, and for each that is drawn the size it is drawn at');
    is(join(' ', ImgpixConsumer::info('not a picture')), join(' ', $E{IMAGE}, $KIND{unknown}, 0, 0, 0), 'what is no picture has no size and is of no kind');
    is(join(' ', ImgpixConsumer::info('')), join(' ', $E{IMAGE}, $KIND{unknown}, 0, 0, 0), 'nor have no bytes at all');

    Image::Pixels::_allocator_hook(0);
    my @starved = ImgpixConsumer::info($first{webp}{bytes});
    my $asked   = Image::Pixels::_allocator_calls();
    Image::Pixels::_allocator_restore();
    is(join(' ', @starved[ 0, 1 ], $asked), join(' ', $E{OK}, $KIND{webp}, 0), 'and with no memory to be had it answers all the same, since it asks for none');
}

# ---- inflate ---------------------------------------------------------------------

# A text of 300 letters, drawn by sums that give the same numbers on every
# perl, kept to 32 bits by a remainder and never by a mask, which a perl with
# integers of 32 bits cannot lay on a product that long. And a stream of the
# text of each kind of block there is. The first is
# written here. The other two were written by the common library, once, and
# are kept as they came.
my $letters = do {
    my $state = 20261129;
    my @from  = split //, "eeeeeeeeeeeettttttttaaaaaaaoooooooiiiiiinnnnnnsssssrrrrrhhhhlllddcu  \n";
    join '', map { $state = ($state * 1664525 + 1013904223) % 4294967296; $from[ ($state >> 8) % @from ] } 1 .. 300;
};
sub check {
    my ($low, $high) = (1, 0);
    for my $byte (unpack 'C*', $_[0]) {
        $low  = ($low + $byte) % 65521;
        $high = ($high + $low) % 65521;
    }
    return pack 'n n', $high, $low;
}
my %stream = (
    'not packed' => "\x78\x01\x01" . pack('v v', length $letters, 0xFFFF ^ length $letters) . $letters . check($letters),
    'in the fixed codes' => pack('H*',
    '78014bcd4bcd4f2c4ecdcc2fc9e44a4c4d4dcd5348cd4b49cccb2fce4ccd294e2d4a4c050a7295649494a4a6660295e6' .
    '9516972416979494e4a4028580ba7272f212534b328b5213137332808a525381a62516e70195e7e71597e467a62a0015' .
    '95002d014ae6e5e7a7e627a70289d422a07c625166517e497e4a51716a49514e4e717e09574a5e49a602d0c4cc94a2bc' .
    'a2bce2e4e2cca262aed4cce2c40ca0ddf989f9a919f95c459989a940f34bf281ce4ccdcbc9cf4ccc00999f023414e8b8' .
    '9c7ca0f3121313f33215f28b53538b32f33272f28af2f333804e4cce48cc494d290132521512f3801ecac8cfcc2b013a' .
    '4b210fe8da9c7ca0b6d4c4fce2bc927ca0b7735233327332f212817ecbc84fce2b4a2c020057507978'),
    'bringing its own codes' => pack('H*',
    '78da158f418a45410803f77d8abe9abc0e28880175eeff331b118db182026d10dc3806a02eea59710239688386677d17' .
    '0849eb6fd66677131ae92ab30c1b0db3748900b9d994e4ac5906ae44ab275a16097e50416b6f1dcde5ebc176e670cfab' .
    '8d2bc7785d5df34df41cc498eb378d709e0e83fc97c24425c3fcdfffc9547049e19959c5e5001de5594dba103fb7c45b' .
    '35b8560ae48c5a61dd126d5267304e2d153be1915ea66cceafdafa0757507978'),
);
{
    my %kind = map { $_ => (ord(substr $stream{$_}, 2, 1) >> 1) & 3 } keys %stream;
    is_deeply(\%kind, { 'not packed' => 0, 'in the fixed codes' => 1, 'bringing its own codes' => 2 }, 'three streams of 300 letters, one of each kind of block');
    for my $how (sort keys %stream) {
        my $packed = $stream{$how};
        is_deeply([ ImgpixConsumer::inflate($packed, 300) ], [ $E{OK}, $letters, 'kept to its room' ], "inflate unpacks the one $how, into the room it was given and no more");
        is_deeply([ Image::Pixels::_inflate($packed, 300) ], [ $words{ $E{OK} }, $letters ], 'as the engine does when it is asked from Perl');
        my @refused = grep { my ($code, undef, $kept) = ImgpixConsumer::inflate($packed, $_); $code != $E{IMAGE} || $kept ne 'kept to its room' } 299, 301, 0, 1000;
        is_deeply(\@refused, [], 'asked for a byte fewer, a byte more, none or a thousand, it is refused, and writes nothing past the room for those');
        my @early = grep { (ImgpixConsumer::inflate(substr($packed, 0, $_), 300))[0] != $E{IMAGE} } 0 .. length($packed) - 1;
        is_deeply(\@early, [], 'and cut short at any of its ' . length($packed) . ' bytes it is refused');
    }
    is_deeply([ ImgpixConsumer::inflate($nothing, 0) ], [ $E{OK}, '', 'kept to its room' ], 'a stream that holds nothing is unpacked into no room at all');
    is((ImgpixConsumer::inflate('not a stream', 5))[0], $E{IMAGE}, 'and what is no stream is refused');
}

# ---- the words -------------------------------------------------------------------
{
    is_deeply([ map { ImgpixConsumer::format_name($_) } 0 .. $#kinds ], \@kinds, 'format_name has a word for each kind, and they are the words the Perl functions use');
    is_deeply([ map { ImgpixConsumer::format_name($_) } -1, scalar(@kinds), 77, 100000, -100000 ], [ ('unknown') x 5 ], 'and unknown for a number that is none of them');
    my $count = Image::Pixels::_error_count();
    is_deeply([ grep { ImgpixConsumer::error_message($_) ne $words{$_} } 0 .. $count - 1 ], [], "error_message has the engine's words for each of its $count answers");
    is_deeply([ map { ImgpixConsumer::error_message($_) } -1, $count, 100000 ], [ ('unknown error') x 3 ], 'and words of its own for a number that is none of them');
}

# ---- how a picture is written, as a compiler lays it out -------------------------

# The structure that says how a picture is written, packed as the header
# lays it out: its own size, its kind, a quality, flags and four bytes of a
# colour. room cuts it to its first so many bytes, which is what a caller
# built against a shorter structure hands over. The consumer hands it on in
# room of exactly its length, so a read past that is one that whatever
# watches memory sees.
sub how {
    my ($format, %with) = @_;
    my $whole = pack 'L l l L C4', $with{size} // 20, $format, $with{quality} // 0, $with{flags} // 0, @{ $with{over} || [ 0, 0, 0, 0 ] };
    return substr $whole, 0, $with{room} // 20;
}
my $png      = how($KIND{png});
my $no_bytes = 'null 0';

# What encode gave, in a line: its answer, how many bytes and their digest
# or that there were none, and what the structure held once they were given
# back.
sub file_line {
    my ($code, $bytes, $left) = @_;
    return join ' ', $code, defined $bytes ? (length($bytes), Digest::SHA::sha256_hex($bytes)) : 'none', "left $left";
}

sub names_in {
    my ($in) = @_;
    opendir my $all, $in or die "cannot read $in: $!";
    my @names = sort grep { !/\A\.\.?\z/ } readdir $all;
    closedir $all;
    return "@names";
}

{
    my ($bytes, $bytes_at, $len_at, $how, @how_at) = ImgpixConsumer::written_sizes();
    is_deeply([ $bytes, $bytes_at, $len_at ], [ $pointer + $Config{sizesize}, 0, $pointer ], 'the bytes of a file are where they are and then how many of them there are');
    is_deeply([ $how, @how_at ], [ 20, 0, 4, 8, 12, 16 ],
        'how a picture is written is twenty bytes on every machine: its own size, its kind, a quality, flags and four bytes of a colour');
    is(length $png, $how, 'which is what is packed here to say it');
}

# ---- encode ----------------------------------------------------------------------
{
    my (@wrong, @differ, @back, @other, @cut, @kept, %kinds);
    my $written = 0;
    for my $set ($dir, q{t/data/pixels}) {
        open my $list, '<', "$set/manifest.txt" or die "cannot read $set/manifest.txt: $!";
        while (my $line = <$list>) {
            next if $line =~ /^#/;
            my ($name, $kind, $verdict, $wide, $high, $digest) = split ' ', $line;
            next unless defined $verdict && $verdict eq 'drawn';
            my @drawn = ImgpixConsumer::decode(slurp("$set/$name"), undef);
            my $rgba  = $drawn[4];
            unless ($drawn[0] == $E{OK} && defined $rgba && Digest::SHA::sha256_hex($rgba) eq $digest) {
                push @wrong, "$set/$name was not drawn as its list says";
                next;
            }
            my ($code, $file, $left) = ImgpixConsumer::encode($rgba, $wide, $high, $png);
            unless ($code == $E{OK} && defined $file && $left eq $no_bytes) {
                push @wrong, "$set/$name: " . file_line($code, $file, $left);
                next;
            }
            push @differ, "$set/$name" if $file ne Image::Pixels::encode({ width => $wide, height => $high, rgba => $rgba }, format => q{png});
            my @as_bmp = ImgpixConsumer::encode($rgba, $wide, $high, how($KIND{bmp}));
            push @other, "$set/$name" if file_line(@as_bmp) ne file_line($E{OK}, Image::Pixels::encode({ width => $wide, height => $high, rgba => $rgba }, format => q{bmp}), $no_bytes);
            my @as_gif = ImgpixConsumer::encode($rgba, $wide, $high, how($KIND{gif}));
            push @cut, "$set/$name" if file_line(@as_gif) ne file_line($E{OK}, Image::Pixels::encode({ width => $wide, height => $high, rgba => $rgba }, format => q{gif}), $no_bytes);
            my @as_webp = ImgpixConsumer::encode($rgba, $wide, $high, how($KIND{webp}));
            push @kept, "$set/$name" if file_line(@as_webp) ne file_line($E{OK}, Image::Pixels::encode({ width => $wide, height => $high, rgba => $rgba }, format => q{webp}), $no_bytes);
            my @whole = defined $as_webp[1] ? ImgpixConsumer::decode($as_webp[1], undef) : ();
            push @kept, "$set/$name read again: " . line(@whole)
                if !@whole || line(@whole) ne join(' ', $E{OK}, $KIND{webp}, $wide, $high, 4 * $wide * $high, $digest, "left $nothing_left");
            my @again = ImgpixConsumer::decode($file, undef);
            push @back, "$set/$name: " . line(@again)
                if line(@again) ne join(' ', $E{OK}, $KIND{png}, $wide, $high, 4 * $wide * $high, $digest, "left $nothing_left");
            $kinds{$kind}++;
            $written++;
        }
        close $list;
    }
    is_deeply(\@wrong, [], "encode from C writes each of $written pictures, every one that is drawn in the two lists, and takes back the bytes it gave");
    is_deeply(\@differ, [], 'in the bytes that encode from Perl writes for the same pixels');
    is_deeply(\@back, [], q{and decode draws each of them again, from C, as the pixels it was written from});
    is_deeply(\@other, [], q{each is also written from C as a BMP, in the bytes that encode from Perl writes for one});
    is_deeply(\@cut, [], q{and as a GIF, its colours cut to a table where they are too many, in the bytes that encode from Perl writes for one});
    is_deeply(\@kept, [], q{and as a WebP, in the bytes that encode from Perl writes for one, which decode draws again from C as every pixel that went in});
    cmp_ok($written, '>=', 370, 'which were more than 370 pictures');
    is(join(' ', sort keys %kinds), 'bmp gif jpeg png webp', 'read from files of all five kinds');
}

{
    # Two pixels, and every way of asking for them that is the caller's
    # mistake. Nothing of a side that is refused is read, so the two are
    # enough for sides of any length.
    my $two     = pack 'C8', 0x10, 0x20, 0x30, 0xFF, 0x40, 0x50, 0x60, 0x80;
    my $refused = join ' ', $E{ARGUMENT}, 'none', "left $no_bytes";
    my $whole   = file_line($E{OK}, Image::Pixels::encode({ width => 2, height => 1, rgba => $two }, format => 'png'), $no_bytes);
    is(file_line(ImgpixConsumer::encode($two, 2, 1, $png)), $whole, q{two pixels are written from C as they are from Perl});
    is(file_line(ImgpixConsumer::encode($two, 2, 1, how($KIND{bmp}))), file_line($E{OK}, Image::Pixels::encode({ width => 2, height => 1, rgba => $two }, format => q{bmp}), $no_bytes),
        q{and as a BMP, the other kind that is written, they are the BMP that is written from Perl});
    is(file_line(ImgpixConsumer::encode($two, 2, 1, how($KIND{gif}))), file_line($E{OK}, Image::Pixels::encode({ width => 2, height => 1, rgba => $two }, format => q{gif}), $no_bytes),
        q{and as a GIF they are the GIF that is written from Perl});
    is(file_line(ImgpixConsumer::encode($two, 2, 1, how($KIND{webp}))), file_line($E{OK}, Image::Pixels::encode({ width => 2, height => 1, rgba => $two }, format => q{webp}), $no_bytes),
        q{and as a WebP they are the WebP that is written from Perl: all five kinds are written through the table});
    {
        # A WebP whose side is too long is known from its sides as well.
        Image::Pixels::_allocator_hook(-1);
        my $said  = file_line(ImgpixConsumer::encode($two, 16385, 1, how($KIND{webp})));
        my $asked = Image::Pixels::_allocator_calls();
        Image::Pixels::_allocator_restore();
        is("$said, and $asked asked for", "$refused, and 0 asked for", q{a WebP a pixel wider than one can be is refused from its sides alone, before any memory is asked for});
    }
    {
        # A GIF whose side is too long is known from its sides too.
        Image::Pixels::_allocator_hook(-1);
        my $said  = file_line(ImgpixConsumer::encode($two, 65536, 1, how($KIND{gif})));
        my $asked = Image::Pixels::_allocator_calls();
        Image::Pixels::_allocator_restore();
        is("$said, and $asked asked for", "$refused, and 0 asked for", q{a GIF a pixel wider than one can be is refused from its sides alone, before any memory is asked for});
    }
    {
        # A JPEG is the kind that has settings. Each is taken through the
        # table as it is from Perl: the bytes are the same. clear is a
        # picture with pixels that are not solid, so that what they are
        # laid on shows.
        my $clear   = { width => 9, height => 7, rgba => join q{}, map { pack q{C4}, ($_ * 37) & 255, ($_ * 59) & 255, ($_ * 101) & 255, ($_ * 4) & 255 } 0 .. 62 };
        my @sides   = @{$clear}{qw(rgba width height)};
        my $through = sub { return file_line(ImgpixConsumer::encode(@sides, how($KIND{jpeg}, @_))) };
        my $perl    = sub { return file_line($E{OK}, Image::Pixels::encode($clear, format => q{jpeg}, @_), $no_bytes) };
        is($through->(), $perl->(), q{a JPEG is written from C as it is from Perl, with nothing asked of it});
        is($through->(quality => 85), $perl->(), q{which is a quality of 85});
        my @differ = grep { $through->(quality => $_) ne $perl->(quality => $_) } 1, 2, 49, 50, 51, 84, 99, 100;
        is_deeply(\@differ, [], q{a quality from 1 to 100 is the quality it is from Perl});
        is($through->(flags => $number{IMGPIX_ABI_HOW_COLOUR_FULL}), $perl->(colour => q{full}), q{the flag for colour kept whole is colour => 'full'});
        isnt($perl->(colour => q{full}), $perl->(), q{which is other bytes than colour at half size});
        is($through->(flags => $number{IMGPIX_ABI_HOW_OVER}, over => [ 10, 200, 90, 0 ]), $perl->(over => [ 10, 200, 90 ]), q{the flag for a colour to lay pixels on, and the colour, are over => [10, 200, 90]});
        is($through->(flags => $number{IMGPIX_ABI_HOW_OVER}), $perl->(over => [ 0, 0, 0 ]), q{with the flag and a colour of noughts the pixels are laid on black});
        is($through->(over => [ 10, 200, 90, 0 ]), $perl->(), q{and a colour that no flag says is given is not looked at: they are laid on white});
        is($through->(quality => 30, flags => 3, over => [ 1, 2, 3, 0 ]), $perl->(quality => 30, colour => q{full}, over => [ 1, 2, 3 ]), q{all three at once are all three});

        # How much of the structure is read shows now: a quality that lies
        # past the end a structure says it has is not the quality.
        is($through->(size => 12, room => 12, quality => 30), $perl->(quality => 30), q{a structure of 12 bytes has a quality, and a JPEG is written at it});
        is($through->(size => 11, room => 11, quality => 30), $perl->(), q{one of 11 has not the whole of one, and the JPEG is written at 85});
        is($through->(size => 8, quality => 30, flags => 3, over => [ 1, 2, 3, 0 ]), $perl->(), q{and one of 8, with a quality, flags and a colour lying after its end, asks for this module's own choice of everything});
        is($through->(size => 16, quality => 30, flags => 1, over => [ 1, 2, 3, 0 ]), $perl->(quality => 30, colour => q{full}), q{one of 16 has its flags and no colour});
    }
    {
        # A picture too large for its kind is known from its sides. The two
        # pixels are all that is handed over, and none is looked at.
        Image::Pixels::_allocator_hook(-1);
        my $said  = file_line(ImgpixConsumer::encode($two, 1431655747, 1, how($KIND{bmp})));
        my $asked = Image::Pixels::_allocator_calls();
        Image::Pixels::_allocator_restore();
        is("$said, and $asked asked for", "$refused, and 0 asked for", q{a BMP whose file would be longer than one can be is refused from its sides alone, before any memory is asked for});
    }

    my @mistakes = (
        [ 'a width of 0',                                      0,          1,          $png ],
        [ 'a height of 0',                                     2,          0,          $png ],
        [ 'no side at all',                                    0,          0,          $png ],
        [ 'a width one longer than a PNG holds',               2147483648, 1,          $png ],
        [ 'a height one longer than a PNG holds',              1,          2147483648, $png ],
        [ 'the longest sides that 32 bits can say',            4294967295, 4294967295, $png ],
        [ 'nothing said of how',                               2,          1,          undef ],
        [ 'no kind',                                           2,          1,          how($KIND{unknown}) ],
        [ 'a kind one after the last',                         2,          1,          how(scalar @kinds) ],
        [ 'a kind one under the first',                        2,          1,          how(-1) ],
        [ 'the greatest number a kind could be',               2,          1,          how(2147483647) ],
        [ 'the least number a kind could be',                  2,          1,          how(-2147483648) ],
        [ q{a WebP a pixel wider than one can be},               16385,      1,          how($KIND{webp}) ],
        [ q{a WebP a pixel taller than one can be},              1,          16385,      how($KIND{webp}) ],
        [ q{a quality with a WebP, which has no use for one},    2,          1,          how($KIND{webp}, quality => 50) ],
        [ q{a WebP told to store its colour whole},              2,          1,          how($KIND{webp}, flags => $number{IMGPIX_ABI_HOW_COLOUR_FULL}) ],
        [ q{a WebP told what to lay its pixels on},              2,          1,          how($KIND{webp}, flags => $number{IMGPIX_ABI_HOW_OVER}, over => [ 1, 2, 3, 0 ]) ],
        [ q{a GIF a pixel wider than one can be},                65536,      1,          how($KIND{gif}) ],
        [ q{a GIF a pixel taller than one can be},               1,          65536,      how($KIND{gif}) ],
        [ q{a quality with a GIF, which has no use for one},     2,          1,          how($KIND{gif}, quality => 50) ],
        [ q{a GIF told to store its colour whole},               2,          1,          how($KIND{gif}, flags => $number{IMGPIX_ABI_HOW_COLOUR_FULL}) ],
        [ q{a GIF told what to lay its pixels on},               2,          1,          how($KIND{gif}, flags => $number{IMGPIX_ABI_HOW_OVER}, over => [ 1, 2, 3, 0 ]) ],
        [ q{a JPEG with a quality of 101},                       2,          1,          how($KIND{jpeg}, quality => 101) ],
        [ q{a JPEG with a quality under 0},                      2,          1,          how($KIND{jpeg}, quality => -1) ],
        [ q{a JPEG with a flag that has no name},                2,          1,          how($KIND{jpeg}, flags => 8) ],
        [ q{a JPEG with every flag at once},                     2,          1,          how($KIND{jpeg}, flags => 4294967295) ],
        [ q{a JPEG laid on a colour whose fourth byte is not 0}, 2,          1,          how($KIND{jpeg}, flags => $number{IMGPIX_ABI_HOW_OVER}, over => [ 1, 2, 3, 4 ]) ],
        [ q{a JPEG a pixel wider than one can be},               65536,      1,          how($KIND{jpeg}) ],
        [ q{a JPEG a pixel taller than one can be},              1,          65536,      how($KIND{jpeg}) ],
        [ q{a quality with a BMP, which has no use for one},     2,          1,          how($KIND{bmp}, quality => 50) ],
        [ q{a BMP told to store its colour whole},              2,          1,          how($KIND{bmp}, flags => $number{IMGPIX_ABI_HOW_COLOUR_FULL}) ],
        [ q{a BMP a pixel wider than a file of one can be},     1431655747, 1,          how($KIND{bmp}) ],
        [ q{a BMP a row taller than a file of one can be},      1,          1073741811, how($KIND{bmp}) ],
        [ q{a BMP of the longest sides that 32 bits can say},   4294967295, 4294967295, how($KIND{bmp}) ],
        [ 'a quality of 101',                                  2,          1,          how($KIND{png}, quality => 101) ],
        [ 'a quality under 0',                                 2,          1,          how($KIND{png}, quality => -1) ],
        [ 'a quality of 1 with a PNG, which has no use for one', 2,        1,          how($KIND{png}, quality => 1) ],
        [ 'a quality of 100 with a PNG',                       2,          1,          how($KIND{png}, quality => 100) ],
        [ 'a flag with no name',                               2,          1,          how($KIND{png}, flags => 8) ],
        [ 'the highest flag there could be',                   2,          1,          how($KIND{png}, flags => 2147483648) ],
        [ 'every flag at once',                                2,          1,          how($KIND{png}, flags => 4294967295) ],
        [ 'a PNG told to store its colour whole',              2,          1,          how($KIND{png}, flags => $number{IMGPIX_ABI_HOW_COLOUR_FULL}) ],
        [ 'a PNG told what to lay its pixels on',              2,          1,          how($KIND{png}, flags => $number{IMGPIX_ABI_HOW_OVER}, over => [ 1, 2, 3, 0 ]) ],
        [ 'a colour to lay pixels on whose fourth byte is not 0', 2,       1,          how($KIND{png}, flags => $number{IMGPIX_ABI_HOW_OVER}, over => [ 1, 2, 3, 4 ]) ],
    );
    my @taken = grep { file_line(ImgpixConsumer::encode($two, @$_[ 1 .. 3 ])) ne $refused } @mistakes;
    is_deeply([ map { $_->[0] } @taken ], [], 'each of ' . @mistakes . ' mistakes of the caller is refused as one, and leaves no bytes and no length where the bytes were to go');
    is(file_line(ImgpixConsumer::encode($two, 2, 1, how($KIND{png}, over => [ 9, 9, 9, 9 ]))), $whole,
        'a colour that no flag says is given is not looked at');
    my @fitted = grep { file_line(ImgpixConsumer::encode($two, 2, 1, how($KIND{$_}, flags => $number{IMGPIX_ABI_HOW_FITTING})))
                            ne file_line($E{OK}, Image::Pixels::encode({ width => 2, height => 1, rgba => $two }, format => $_), $no_bytes) } qw(png jpeg gif bmp webp);
    is_deeply(\@fitted, [], q{the flag that says to leave out what does not fit is a flag of every kind, and with nothing to leave out it changes nothing});

    # A structure of how a picture is written says how long it is, and no
    # more of it is read than that. One too short to name a kind is refused.
    my @short = grep { file_line(ImgpixConsumer::encode($two, 2, 1, how($KIND{png}, size => $_, room => $_ < 4 ? 4 : $_))) ne $refused } 0 .. 7;
    is_deeply(\@short, [], 'a structure that says it is under 8 bytes, which is less than its size and its kind together, is refused');
    my @sized = grep { file_line(ImgpixConsumer::encode($two, 2, 1, how($KIND{png}, size => $_, room => $_ > 20 ? 20 : $_))) ne $whole } 8 .. 40, 65536, 4294967295;
    is_deeply(\@sized, [], 'one of 8 bytes or of any length above it is taken, in room of that many and never more than the 20 this module knows');

    # What lies after the size a structure says it has is not looked at.
    # Here it is all there, and is all that would be refused if it were.
    my %wild = (quality => 101, flags => 4294967295, over => [ 9, 9, 9, 9 ]);
    my @read = grep { file_line(ImgpixConsumer::encode($two, 2, 1, how($KIND{png}, size => $_, %wild))) ne $whole } 8 .. 11;
    is_deeply(\@read, [], 'a structure that ends before its quality does is taken with a quality of 101 lying after its end');
    delete $wild{quality};
    @read = grep { file_line(ImgpixConsumer::encode($two, 2, 1, how($KIND{png}, size => $_, %wild))) ne $whole } 12 .. 15;
    is_deeply(\@read, [], 'and one that ends before its flags do, with every flag there is lying after its end');
    my @unread = grep { file_line(ImgpixConsumer::encode($two, 2, 1, how($KIND{png}, size => $_, %wild))) ne $refused } 16 .. 24;
    is_deeply(\@unread, [], 'where the flags are inside it they are read, and refused');
    is(file_line(ImgpixConsumer::encode($two, 2, 1, how($KIND{png}, size => 12, room => 12, quality => 50))), $refused,
        'a structure of 12 bytes has a quality, and a PNG has no use for one');
    is(file_line(ImgpixConsumer::encode($two, 2, 1, how($KIND{png}, size => 11, room => 11, quality => 50))), $whole,
        'and one of 11 has not the whole of one, so it has none');
}

# ---- encode_file -----------------------------------------------------------------
{
    my $out     = File::Temp::tempdir(CLEANUP => 1);
    my $picture = $first{png};
    my $perl    = Image::Pixels::decode($picture->{bytes});
    my @is      = @{$perl}{qw(rgba width height)};
    my $file    = Image::Pixels::encode($perl, format => 'png');
    my $other   = Image::Pixels::decode($first{gif}{bytes});
    my $to      = File::Spec->catfile($out, 'written.png');

    is_deeply([ ImgpixConsumer::encode_file($to, @is, $png, 1) ], [ $E{OK}, 0 ], 'encode_file writes a picture where it is told, and has no reason of the system\'s to give');
    is(slurp($to), $file, 'in the bytes encode gives for those pixels');
    my @got = ImgpixConsumer::decode_file($to, undef);
    pop @got;
    is(line(@got), join(' ', $E{OK}, $KIND{png}, @is[ 1, 2 ], length $is[0], $picture->{digest}, "left $nothing_left"),
        'which decode_file draws as the picture it was written from');
    is(names_in($out), 'written.png', 'and nothing is left beside it');
    is_deeply([ ImgpixConsumer::encode_file($to, @{$other}{qw(rgba width height)}, $png, 0) ], [ $E{OK}, -1 ],
        'with nowhere to say why, another picture is written over it all the same');
    is(slurp($to), Image::Pixels::encode($other, format => 'png'), 'and is what is there now');

    # The kind, where none is named, is the one the path ends as.
    my $by_ending = how($KIND{unknown});
    for my $name ('small.png', 'LARGE.PNG', 'Mixed.PnG') {
        my $path = File::Spec->catfile($out, $name);
        is_deeply([ ImgpixConsumer::encode_file($path, @is, $by_ending, 1), slurp($path) ], [ $E{OK}, 0, $file ],
            "with no kind named, $name is written as the kind its ending names");
    }
    {
        my $path = File::Spec->catfile($out, q{ends.bmp});
        is_deeply([ ImgpixConsumer::encode_file($path, @is, $by_ending, 1), slurp($path) ], [ $E{OK}, 0, Image::Pixels::encode($perl, format => q{bmp}) ],
            q{and ends.bmp is written as a BMP});
        $path = File::Spec->catfile($out, q{ends.GIF});
        is_deeply([ ImgpixConsumer::encode_file($path, @is, $by_ending, 1), slurp($path) ], [ $E{OK}, 0, Image::Pixels::encode($perl, format => q{gif}) ],
            q{and ends.GIF as a GIF});
        $path = File::Spec->catfile($out, q{ends.WebP});
        is_deeply([ ImgpixConsumer::encode_file($path, @is, $by_ending, 1), slurp($path) ], [ $E{OK}, 0, Image::Pixels::encode($perl, format => q{webp}) ],
            q{and ends.WebP as a WebP});
        for my $name (q{ends.jpg}, q{ENDS.JPEG}) {
            $path = File::Spec->catfile($out, $name);
            is_deeply([ ImgpixConsumer::encode_file($path, @is, $by_ending, 1), slurp($path) ], [ $E{OK}, 0, Image::Pixels::encode($perl, format => q{jpeg}) ],
                "and $name as a JPEG");
        }
    }
    for my $name ('words.txt', 'later.jpg', 'none') {
        my $path = File::Spec->catfile($out, $name);
        is_deeply([ ImgpixConsumer::encode_file($path, @is, $png, 1), slurp($path) ], [ $E{OK}, 0, $file ],
            "and with a PNG named, $name is written as one whatever it ends as");
    }
    my $there = names_in($out);
    my @named = grep { my $path = File::Spec->catfile($out, $_); "@{[ ImgpixConsumer::encode_file($path, @is, $by_ending, 1) ]}" ne "$E{ARGUMENT} 0" || -e $path }
        'ends-as-nothing', 'ends.as-none', 'ends.png.txt', 'ends.png.', q{ends.pngs}, q{ends.jpgs}, q{ends.jpe}, q{ends.gifs}, q{ends.webps}, q{ends.web};
    is_deeply(\@named, [], 'with no kind named, a path that ends as no picture does is refused and nothing is made there');

    # A refusal makes nothing, and leaves what was at the path as it was.
    my $kept = slurp($to);
    my @made;
    for my $row ([ 'a width of 0', $is[0], 0, $is[2], $png ], [ 'a height of 0', $is[0], $is[1], 0, $png ], [ 'nothing said of how', @is, undef ],
                 [ 'a quality with a PNG', @is, how($KIND{png}, quality => 90) ], [ 'a flag with no name', @is, how($KIND{png}, flags => 8) ],
                 [ 'a structure too short to name a kind', @is, how($KIND{png}, size => 4, room => 4) ],
                 [ 'a kind that is none', @is, how(77) ]) {
        my ($what, @with) = @$row;
        my $fresh = File::Spec->catfile($out, 'refused.png');
        push @made, "$what, at a new path" if "@{[ ImgpixConsumer::encode_file($fresh, @with, 1) ]}" ne "$E{ARGUMENT} 0" || -e $fresh;
        push @made, "$what, with nowhere to say why" if "@{[ ImgpixConsumer::encode_file($fresh, @with, 0) ]}" ne "$E{ARGUMENT} -1" || -e $fresh;
        push @made, "$what, at a path that is taken" if "@{[ ImgpixConsumer::encode_file($to, @with, 1) ]}" ne "$E{ARGUMENT} 0" || slurp($to) ne $kept;
    }
    is_deeply(\@made, [], 'what encode refuses, encode_file refuses with no reason of the system\'s, makes no file for, and leaves what was at the path as it was');
    is_deeply([ ImgpixConsumer::encode_file(undef, @is, $png, 1) ], [ $E{ARGUMENT}, 0 ], 'no path at all is the caller\'s mistake');
    is(names_in($out), $there, 'and after all of those the directory holds what it held');

    # What the system will not have written.
    my $nowhere = File::Spec->catfile($out, 'no-such-directory', 'picture.png');
    is_deeply([ ImgpixConsumer::encode_file($nowhere, @is, $png, 1) ], [ $E{WRITE}, Errno::ENOENT ],
        'in a directory that is not there a picture could not be written, and the system\'s number for that is written where the caller said');
    is_deeply([ ImgpixConsumer::encode_file($nowhere, @is, $png, 0) ], [ $E{WRITE}, -1 ], 'and nowhere, when the caller gave nowhere to write it');
    is(ImgpixConsumer::error_message($E{WRITE}), 'the file could not be written', 'the words for that answer are the engine\'s');
    is_deeply([ ImgpixConsumer::encode_file('', @is, $png, 1) ], [ $E{WRITE}, Errno::ENOENT ], 'a path with nothing in it names no file');
    my $taken = File::Spec->catdir($out, 'a-directory.png');
    mkdir $taken or die "cannot make $taken: $!";
    my ($code, $why) = ImgpixConsumer::encode_file($taken, @is, $png, 1);
    is($code, $E{WRITE}, 'a path that is a directory is not written over');
    # Not nought, and not the -1 the consumer began with. No more is said of
    # it than that: there are systems whose numbers for a reason are under
    # nought.
    ok($why != 0 && $why != -1, 'for a reason that is the system\'s') or diag("the reason written was $why");
    ok(-d $taken, 'and is a directory still');
    is(names_in($out), join(q{ }, sort(split(q{ }, $there), q{a-directory.png})), q{with no new file left beside any of them});
}

# ---- whose memory the bytes are -----------------------------------------------------
{
    my $perl = Image::Pixels::decode($first{jpeg}{bytes});
    my $file = Image::Pixels::encode($perl, format => 'png');
    Image::Pixels::_allocator_hook(-1);
    my ($code, $len) = ImgpixConsumer::hold_bytes(@{$perl}{qw(rgba width height)});
    my $held = Image::Pixels::_allocator_live();
    is($code, $E{OK}, 'a consumer that keeps the bytes it was given');
    is($len, length $file, 'has that many of them');
    is($held, 1, 'in memory that is this module\'s and is still held: one piece of it, and nothing of the work that made them');
    is(ImgpixConsumer::held_bytes(), $file, 'which are the file, long after the pixels it was written from were let go');
    is(ImgpixConsumer::let_bytes_go(), $no_bytes, 'given back, they leave a structure with nothing in it');
    is(Image::Pixels::_allocator_live(), 0, 'and the memory is this module\'s again');
    is(ImgpixConsumer::let_bytes_go(), $no_bytes, 'and given back a second time, nothing happens');
    is(Image::Pixels::_allocator_live(), 0, 'to the memory either');
    Image::Pixels::_allocator_restore();
}

# ---- memory that runs out while a picture is written ----------------------------------
{
    my $out = File::Temp::tempdir(CLEANUP => 1);
    my $to  = File::Spec->catfile($out, 'starved.png');
    my (@wrong, @held, @made, $ran_out, $grew);
    # The first picture of each kind is small, and its file fits the room
    # the bytes begin with. The one of the list with the most pixels does
    # not, so the bytes grow while it is written.
    my ($largest) = sort { $b->{wide} * $b->{high} <=> $a->{wide} * $a->{high} } grep { $_->{drawn} } @pictures;
    for my $picture ((map { $first{$_} } sort keys %first), $largest) {
        my $name = $picture->{name};
        my $perl = Image::Pixels::decode($picture->{bytes});
        my @is   = @{$perl}{qw(rgba width height)};
        my $file = Image::Pixels::encode($perl, format => 'png');
        $grew++ if length $file > 256;
        for my $way ([ 'encode', sub { file_line(ImgpixConsumer::encode(@is, $png)) }, file_line($E{OK}, $file, $no_bytes), join(' ', $E{MEMORY}, 'none', "left $no_bytes") ],
                     [ 'encode_file', sub { join ' ', ImgpixConsumer::encode_file($to, @is, $png, 1) }, "$E{OK} 0", "$E{MEMORY} 0" ]) {
            my ($by, $call, $whole, $starved) = @$way;
            Image::Pixels::_allocator_hook(-1);
            my $got = $call->();
            my ($calls, $live) = (Image::Pixels::_allocator_calls(), Image::Pixels::_allocator_live());
            Image::Pixels::_allocator_restore();
            push @wrong, "$name by $by, with all the memory there is: $got" if $got ne $whole;
            push @held, "$name by $by, written whole: $live" if $live != 0;
            unlink $to;
            for my $room (0 .. $calls - 1) {
                Image::Pixels::_allocator_hook($room);
                $got = $call->();
                my $left = Image::Pixels::_allocator_live();
                Image::Pixels::_allocator_restore();
                $ran_out++;
                push @wrong, "$name by $by after $room: $got" if $got ne $starved;
                push @held, "$name by $by after $room: $left" if $left != 0;
                push @made, "$name after $room: " . names_in($out) if names_in($out) ne '';
            }
            Image::Pixels::_allocator_hook($calls);
            $got = $call->();
            Image::Pixels::_allocator_restore();
            push @wrong, "$name by $by with memory for all $calls: $got" if $got ne $whole;
            next unless $by eq 'encode_file';
            push @made, "$name with memory for all $calls: " . names_in($out) if names_in($out) ne 'starved.png' || slurp($to) ne $file;
            unlink $to;
        }
    }
    is_deeply(\@wrong, [], "a picture read from each kind and the largest of the list, written from C with memory that ran out $ran_out times, is answered each time that there was none, with no bytes and no length left");
    ok($grew, 'and for one of them at least the bytes had to grow as they were written');
    is_deeply(\@held, [], 'and each time nothing is left held');
    is_deeply(\@made, [], 'nor is any file, or any half of one, left where one was to be written');
    cmp_ok($ran_out, '>=', 40, 'which is often enough to have been tried');
}

is(Image::Pixels::_allocator_live(), 0, 'and when all of it is done, nothing of this module\'s is still held');

done_testing;
