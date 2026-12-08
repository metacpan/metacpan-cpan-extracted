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

# An extension that was built before the table grew. The consumer of
# t/abi-consumer is kept in t/abi-consumer-before as it stood on the day the
# table had seven members, with the header of that day beside it, and is
# built here against that header and not against the one that is installed.
# It asks for the table it knows, which is shorter than the one there is,
# and every member it knows must be where it was: it draws every picture of
# the list, reads the size of every file, unpacks a stream and has its
# words, and not a line of it has changed.
#
# It is what shows that the table grows without a consumer noticing. The
# three files in t/abi-consumer-before are never brought up to date.

eval { alarm 900 };

sub said { my ($code) = @_; return eval { $code->(); 1 } ? 'no croak' : $@ }

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

# The members of the table a header declares, in their order, and each one's
# declaration with its spaces made one.
sub members_of {
    my ($text) = @_;
    my ($table) = $text =~ /^typedef struct imgpix_abi \{\n(.*?)^\} imgpix_abi;/ms;
    my (@names, %declared);
    for my $line (split /\n/, $table // '') {
        next unless $line =~ /\(\*(\w+)\)\(/;
        push @names, $1;
        ($declared{$1} = $line) =~ s/\s+/ /g;
    }
    return (\@names, \%declared);
}

my @members = qw(decode decode_file free_pixels info inflate format_name error_message);
my @kinds   = qw(unknown png jpeg gif bmp webp);
my %KIND    = map { $kinds[$_] => $_ } 0 .. $#kinds;
my $pointer = $Config{ptrsize};
my $then    = 8 + @members * $pointer;

my @errors = Image::Pixels::_errors();
my (%words, %E);
for my $i (0 .. @errors / 2 - 1) {
    my ($name, $words) = @errors[ 2 * $i, 2 * $i + 1 ];
    $words{$i} = $words;
    (my $short = $name) =~ s/\AIMGPIX_(?:E_)?//;
    $E{$short} = $i;
}

# ---- the table there is now -----------------------------------------------------

my $version = Image::Pixels::_abi_version();
my ($size) = said(sub { Image::Pixels::_abi_ptr($version, 4294967295) }) =~ /and this one is (\d+) at /;
ok($size, 'the table there is now says how long it is') or BAIL_OUT('the table gives no size');
cmp_ok($size, '>', $then, "which is longer than the $then bytes it was with seven members");
is(Image::Pixels::_abi_ptr(1, $then), Image::Pixels::_abi_ptr($version, $size), 'and asked for as it was then, it is the table there is now');

# ---- the header of then, and the header of now ------------------------------------

my $source = File::Spec->catdir(Cwd::abs_path($FindBin::Bin), 'abi-consumer-before');
my @files  = ('Makefile.PL', 'ImgpixConsumer.xs', 'imgpix_abi.h');
ok(!(grep { !-f File::Spec->catfile($source, $_) } @files), 'the consumer of then is here: its two files, and the header it was written against')
    or BAIL_OUT("no consumer in $source");
my $text   = slurp(File::Spec->catfile($source, 'imgpix_abi.h'));
my %number = $text =~ /^#define\s+(IMGPIX_ABI_\w+)\s+(\d+)\b/mg;
is($number{IMGPIX_ABI_VERSION}, 1, 'that header is of version 1');
my ($names_then, $declared_then) = members_of($text);
is_deeply($names_then, \@members, 'and its table has seven members');

my $given = eval { require ExtUtils::Configure; ExtUtils::Configure->provider('Image::Pixels', no_sibling => 1) };
ok($given && $given->{from} eq 'record', 'Image::Pixels says where the header of now is')
    or BAIL_OUT('no record of Image::Pixels: ' . ($@ || 'none was found'));
my $installed  = slurp(File::Spec->catfile($given->{dir}, 'imgpix_abi.h'));
my %number_now = $installed =~ /^#define\s+(IMGPIX_ABI_\w+)\s+(\d+)\b/mg;
my ($names_now, $declared_now) = members_of($installed);
cmp_ok(scalar @$names_now, '>', scalar @members, 'the table of now has more members');
is_deeply([ @{$names_now}[ 0 .. $#members ] ], \@members, 'after the seven of then, which are first and in the order they were in');
is_deeply({ map { $_ => $declared_now->{$_} } @members }, $declared_then, 'each declared as it was, to the letter');
{
    # The version is the one number that moves: it is one more for every
    # release that adds a member. Every other number is the number it was.
    my %fixed = %number;
    delete $fixed{IMGPIX_ABI_VERSION};
    is_deeply({ map { $_ => $number_now{$_} } keys %fixed }, \%fixed, 'every number of then but the version is that number now');
    cmp_ok($number_now{IMGPIX_ABI_VERSION}, '>=', 1, 'and the version of now is no earlier');
}
for my $name (qw(imgpix_abi_pixels imgpix_abi_info)) {
    my ($was) = $text      =~ /^typedef struct \{\n(.*?)^\} \Q$name\E;/ms;
    my ($is)  = $installed =~ /^typedef struct \{\n(.*?)^\} \Q$name\E;/ms;
    ok(defined $was && defined $is && $was eq $is, "and $name is laid out as it was");
}

# ---- the consumer of then, built as it was built ----------------------------------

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

# Built beside this file where that can be written to, as t/60-abi.t builds
# its own and for the reasons given there.
my $build = $^O ne 'MSWin32' && $^O ne 'cygwin'
    && eval { File::Temp::tempdir('abi-build-XXXXXX', DIR => Cwd::abs_path($FindBin::Bin), CLEANUP => 1) }
    || File::Temp::tempdir(CLEANUP => 1);
for my $file (@files) {
    File::Copy::copy(File::Spec->catfile($source, $file), File::Spec->catfile($build, $file)) or die "cannot copy $file: $!";
}

my $log = '';
{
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
    is($status, 0, 'the consumer of then configures and builds against the header of then') or do {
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
ok(eval { DynaLoader::bootstrap_inherit('ImgpixConsumer', '0.01'); 1 }, 'and loads beside the Image::Pixels of now, asking for the table it knows')
    or do { diag($@); done_testing; exit };

is_deeply([ ImgpixConsumer::table() ], [ $version, $size, 1, $then ],
    "the table it was given is the one there is now, of $size bytes, and the one its header declares is of $then");
is(ImgpixConsumer::ask(1, $then), 1, 'asking again as it was built to ask gives it the same table');
is(ImgpixConsumer::ask(1, 8), 1, 'and so does asking for less');

# ---- what its header's numbers and structures are to a compiler ---------------------
{
    # The consumer was written when the header had five answers. A number
    # the header was given after that is one it does not name, and is listed
    # here by name.
    my @since = qw(IMGPIX_ABI_E_WRITE);
    my %compiled = ImgpixConsumer::numbers();
    my $most = delete $compiled{IMGPIX_ABI_MOST};
    my %then = %number;
    delete @then{@since};
    is_deeply(\%compiled, \%then, 'every number its header spelled when it was written is that number to the compiler that built it');
    is_deeply([ sort grep { !exists $compiled{$_} } keys %number ], \@since, 'and what that header was given afterwards is all that it does not name');
    is($most, 67108864, 'the most pixels it offers is 67,108,864');

    my ($pixels, $width_at, $height_at, $rgba_at, $format_at, $info, @info_at) = ImgpixConsumer::sizes();
    my $earlier = pop @info_at;
    is_deeply([ $width_at, $height_at, $rgba_at, $format_at ], [ 0, 4, 8, 8 + $pointer ],
        'a picture is its width, its height, where its pixels are and its kind, in that order');
    is($pixels, $pointer == 8 ? 24 : 16, 'in 24 bytes where a pointer is 8 and 16 where it is 4') if $pointer == 8 || $pointer == 4;
    is_deeply([ $info, @info_at ], [ 16, 0, 4, 8, 12 ], 'and what a file says of itself is four numbers of four bytes');
    is($earlier, 8 + 3 * $pointer, 'a table that ends after its third member is that much shorter');
}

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
    is_deeply(\@wrong, [], 'by its own header a table has a member when its size reaches the end of it and not a byte before, for each of the seven');
    is(join(' ', ImgpixConsumer::has($size)), "@members", 'and of the table there is now it sees those seven');
}

# ---- the pictures -----------------------------------------------------------------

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

my $nothing_left = '0 0 null 0';

sub line {
    my ($code, $format, $width, $height, $rgba, $left) = @_;
    return join ' ', $code, $format, $width, $height, defined $rgba ? (length($rgba), Digest::SHA::sha256_hex($rgba)) : 'none', "left $left";
}

{
    my $picture = $first{png};
    my ($declared, $code, $width, $height, $rgba) = ImgpixConsumer::earlier($picture->{bytes});
    is(join(' ', $declared, $code, $width, $height, Digest::SHA::sha256_hex($rgba // '')), join(' ', 8 + 3 * $pointer, $E{OK}, @{$picture}{qw(wide high digest)}),
        'through a declaration that ends after the third member it draws a picture and gives it back, as it did');
}

# ---- what cannot be spelt from here ------------------------------------------------

my $abc     = "\x78\x01\x01\x03\x00\xFC\xFFabc\x02\x4D\x01\x27";
my $nothing = "\x78\xDA\x03\x00\x00\x00\x00\x01";
my $begun   = "\xFF\xD8\xFF and then nothing that a JPEG goes on with";
my $scratch = File::Temp::tempdir(CLEANUP => 1);
my $absent  = File::Spec->catfile($scratch, 'no-such-picture.png');
{
    my @wrong = ImgpixConsumer::misuse($first{png}{bytes}, $begun, $abc, $nothing, $absent);
    my $made  = pop @wrong;
    is_deeply(\@wrong, [], 'every NULL where bytes or a structure are needed is refused as its header says, and what each refusal leaves is what it says');
    is($made, 46, "in the $made checks it made then");
}

# ---- decode and decode_file ----------------------------------------------------------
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
    is_deeply(\@wrong, [], 'decode draws every picture of the list as the list says, kind and size and pixels, and refuses the eight it says are refused');
    is_deeply(\@named, [], 'and format_name has the list\'s word for the kind of every one');
    is_deeply(\@from_file, [], 'decode_file gives the same for the file of every one, with no reason of the system\'s to give');
    is_deeply(\@exact, [], 'each is drawn when exactly its pixels are allowed');
    is_deeply(\@fewer, [], 'and with one fewer is too many, with no pixels left and its kind still said');

    my @got = ImgpixConsumer::decode_file($absent, undef);
    my $why = pop @got;
    is(line(@got), join(' ', $E{FILE}, $KIND{unknown}, 0, 0, 'none', "left $nothing_left"), 'a file that is not there is a file that could not be read, of no kind');
    is($why, Errno::ENOENT, 'and the system\'s number for that is written where the caller said');
}

# ---- whose memory the pixels are -----------------------------------------------------
{
    my $picture = $first{png};
    my $perl    = Image::Pixels::decode($picture->{bytes});
    Image::Pixels::_allocator_hook(-1);
    my ($code, $bytes) = ImgpixConsumer::hold($picture->{bytes});
    my $held = Image::Pixels::_allocator_live();
    is(join(' ', $code, $bytes, $held), join(' ', $E{OK}, length $perl->{rgba}, 1), 'it keeps the pixels it was given, in one piece of this module\'s memory');
    is(ImgpixConsumer::held(), $perl->{rgba}, 'which are the pixels, long after the bytes they came from were let go');
    is(ImgpixConsumer::let_go(), $nothing_left, 'given back, they leave a structure with nothing in it');
    is(Image::Pixels::_allocator_live(), 0, 'and the memory is this module\'s again');
    is(ImgpixConsumer::let_go(), $nothing_left, 'and given back a second time, nothing happens');
    Image::Pixels::_allocator_restore();
}

# ---- info ------------------------------------------------------------------------------
{
    my $images = 't/data/images';
    my (@wrong, $files, $sized);
    open my $list, '<', "$images/manifest.txt" or die "cannot read $images/manifest.txt: $!";
    while (my $line = <$list>) {
        chomp $line;
        next if $line =~ /^#/ || $line eq '';
        my ($name, $origin, $format, $read, $width, $height, $turned) = split /\t/, $line;
        my @got = ImgpixConsumer::info(slurp("$images/$name"));
        $files++;
        $sized++ if $read eq 'yes';
        my @want = $read eq 'yes' ? ($E{OK}, $KIND{$format}, $width, $height, $turned) : ($E{IMAGE}, $KIND{$format}, 0, 0, 0);
        push @wrong, "$name: @got" if "@got" ne "@want";
    }
    close $list;
    is($files, 261, 'the 261 files the size reader is held to');
    is_deeply(\@wrong, [], "info gives of each what its list says: a size for $sized of them, and for the rest no size and the kind they looked like");
}

# ---- inflate ---------------------------------------------------------------------------
{
    is_deeply([ ImgpixConsumer::inflate($abc, 3) ], [ $E{OK}, 'abc', 'kept to its room' ], 'inflate unpacks three letters into the room it was given and no more');
    my @refused = grep { my ($code, undef, $kept) = ImgpixConsumer::inflate($abc, $_); $code != $E{IMAGE} || $kept ne 'kept to its room' } 2, 4, 0, 1000;
    is_deeply(\@refused, [], 'asked for a byte fewer, a byte more, none or a thousand, it is refused, and writes nothing past the room for those');
    is_deeply([ ImgpixConsumer::inflate($nothing, 0) ], [ $E{OK}, '', 'kept to its room' ], 'a stream that holds nothing is unpacked into no room at all');
    is((ImgpixConsumer::inflate('not a stream', 5))[0], $E{IMAGE}, 'and what is no stream is refused');
}

# ---- the words -------------------------------------------------------------------------
{
    is_deeply([ map { ImgpixConsumer::format_name($_) } 0 .. $#kinds ], \@kinds, 'format_name has a word for each kind');
    is_deeply([ map { ImgpixConsumer::format_name($_) } -1, scalar(@kinds), 77 ], [ ('unknown') x 3 ], 'and unknown for a number that is none of them');
    my $count = Image::Pixels::_error_count();
    is_deeply([ grep { ImgpixConsumer::error_message($_) ne $words{$_} } 0 .. $count - 1 ], [],
        "error_message has the engine's words for each of its $count answers, the one it has been given since among them");
    is_deeply([ map { ImgpixConsumer::error_message($_) } -1, $count, 100000 ], [ ('unknown error') x 3 ], 'and words of its own for a number that is none of them');
}

is(Image::Pixels::_allocator_live(), 0, 'and when all of it is done, nothing of this module\'s is still held');

done_testing;
