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

# What a file says beside its pixels, from another extension's C. The seven
# members that version 2 of the table brought are called here by the
# consumer of t/abi-consumer, built as t/60-abi.t builds it, and what each
# gives is held against the Perl functions, which t/32-meta.t, t/34-exif.t
# and t/78-meta-write.t hold to what was put into the files and to what
# programs from outside read out of them.
#
# t/60-abi.t holds the table itself, and the ten members it had before.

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

# An answer as one string, whatever is in it.
sub flat {
    my ($thing) = @_;
    return 'undef' unless defined $thing;
    return '[' . join(',', map { flat($_) } @$thing) . ']' if ref $thing eq 'ARRAY';
    return '{' . join(',', map { "$_=" . flat($thing->{$_}) } sort keys %$thing) . '}' if ref $thing eq 'HASH';
    return unpack 'H*', $thing;
}

my @kinds   = qw(unknown png jpeg gif bmp webp);
my %KIND    = map { $kinds[$_] => $_ } 0 .. $#kinds;
my $pointer = $Config{ptrsize};
my $sized   = $Config{sizesize};

my @errors = Image::Pixels::_errors();
my %E;
for my $i (0 .. @errors / 2 - 1) {
    (my $short = $errors[ 2 * $i ]) =~ s/\AIMGPIX_(?:E_)?//;
    $E{$short} = $i;
}

my $given = eval { require ExtUtils::Configure; ExtUtils::Configure->provider('Image::Pixels', no_sibling => 1) };
ok($given && $given->{from} eq 'record', 'Image::Pixels says where its header is') or BAIL_OUT('no record of Image::Pixels: ' . ($@ || 'none was found'));
my %number = slurp(File::Spec->catfile($given->{dir}, 'imgpix_abi.h')) =~ /^#define\s+(IMGPIX_ABI_\w+)\s+(\d+)\b/mg;
is($number{IMGPIX_ABI_VERSION}, 2, 'and the header is of version 2, which is the version that brought these members');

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


# ---- the structures, as a compiler lays them out -------------------------------

{
    my @sizes = ImgpixConsumer::meta_sizes();
    my $pair  = $pointer + $sized;
    is_deeply([ @sizes[ 0 .. 8 ] ], [ 4 * $pair, map { ($_ * $pair, $_ * $pair + $pointer) } 0 .. 3 ],
        'a piece of text is four things, each where it is and then how long it is: its keyword, its text, its language and its keyword translated');
    is_deeply([ @sizes[ 9 .. 17 ] ], [ 4 * $pair, map { ($_ * $pair, $_ * $pair + $pointer) } 0 .. 3 ],
        'what a file says is four things laid out the same way: an Exif block, a profile, a packet, and the pieces of text and how many');
    is_deeply([ @sizes[ 18 .. 20 ] ], [ 208, 20, 200 ], 'and what is read out of an Exif block is 52 numbers of four bytes on every machine, the first pair of them after five plain ones');
}

# ---- what cannot be spelt from here ------------------------------------------------

my $block = "II\x2A\x00" . pack('V v', 8, 1) . pack('v v V v v', 0x0112, 3, 1, 6, 0) . pack('V', 0);
{
    my @wrong = ImgpixConsumer::misuse_meta(slurp('t/data/smoke/smoke.png'), $block);
    my $made  = pop @wrong;
    is_deeply(\@wrong, [], 'every NULL where bytes or a structure are needed is refused as the header says, and what each refusal leaves is what it says');
    is($made, 42, "in $made checks made where no value from Perl can reach");
    ok(!-e 't/abi-build-no-such-file.png', 'and none of them made a file where it was told to write one and refused');
}

# ---- meta and meta_file --------------------------------------------------------------

# The files of a list: every line of it that names a file that is here.
sub listed {
    my ($set) = @_;
    my $dir = "t/data/$set";
    my @paths;
    open my $list, '<', "$dir/manifest.txt" or die "cannot read $dir/manifest.txt: $!";
    while (my $line = <$list>) {
        next if $line =~ /^[#=~]/ || $line !~ /\S/;
        my ($name) = split /\s/, $line;
        push @paths, "$dir/$name" if -f "$dir/$name";
    }
    close $list;
    return @paths;
}
my @files = map { listed($_) } qw(pictures pixels images meta);
is(scalar @files, 213 + 183 + 261 + 41, 'the files of the four lists');

{
    my (@wrong, @from_file, @left, %answers);
    for my $path (@files) {
        my $bytes = slurp($path);
        my $perl  = Image::Pixels::metadata($bytes);
        my $want  = defined $perl ? "$E{OK} " . flat($perl) : "$E{IMAGE} undef";
        my ($code, $found, $nothing) = ImgpixConsumer::meta($bytes);
        $answers{ defined $perl ? %$perl ? 'something' : 'nothing' : 'no file of a picture' }++;
        push @wrong, "$path: $code " . substr(flat($found), 0, 60) if "$code " . flat($found) ne $want;
        push @left, $path unless $nothing;
        my ($file_code, $file_found, $file_nothing, $why) = ImgpixConsumer::meta_file($path, 1);
        push @from_file, "$path: $file_code, why $why" if "$file_code " . flat($file_found) ne $want || $why != 0 || !$file_nothing;
    }
    is_deeply(\@wrong, [], 'meta from C gives of each what metadata gives from Perl: the same things to the byte, and for what is no file of a picture that it is none');
    is_deeply(\@from_file, [], 'meta_file gives the same for the file of each, with no reason of the system\'s to give');
    is_deeply(\@left, [], 'and what each gave, given back with free_meta, leaves a structure of nothing, as a refusal does');
    cmp_ok($answers{$_} // 0, '>=', 2, "$answers{$_} of them were $_") for 'something', 'nothing', 'no file of a picture';
    cmp_ok($answers{something}, '>=', 100, 'which is enough that say something');

    my $scratch = File::Temp::tempdir(CLEANUP => 1);
    my $absent  = File::Spec->catfile($scratch, 'no-such-picture.png');
    is_deeply([ ImgpixConsumer::meta_file($absent, 1) ], [ $E{FILE}, undef, 1, Errno::ENOENT ],
        'a file that is not there could not be read: nothing is left, and the system\'s number for that is written where the caller said');
    is_deeply([ ImgpixConsumer::meta_file($absent, 0) ], [ $E{FILE}, undef, 1, -1 ], 'and nowhere, when the caller gave nowhere to write it');
    is_deeply([ ImgpixConsumer::meta('not a picture') ], [ $E{IMAGE}, undef, 1 ], 'words are no file of a picture');
    is_deeply([ ImgpixConsumer::meta('BM') ], [ $E{OK}, {}, 1 ], 'and a BMP is one that says nothing');
}

# ---- whose memory it is ---------------------------------------------------------------

my $all = slurp('t/data/meta/png-all.png');
{
    my $perl = Image::Pixels::metadata($all);
    Image::Pixels::_allocator_hook(-1);
    my $code = ImgpixConsumer::hold_meta($all);
    my $held = Image::Pixels::_allocator_live();
    is($code, $E{OK}, 'a consumer that keeps what a file said');
    is($held, 5, 'has it in memory that is this module\'s, and is still held: a block for each of the three things, one for the piece of text, and one for the list of pieces');
    is_deeply(ImgpixConsumer::held_meta(), $perl, 'which is what the file said, long after the bytes it came from were let go');
    is(ImgpixConsumer::let_meta_go(), 1, 'given back, it leaves a structure of nothing');
    is(Image::Pixels::_allocator_live(), 0, 'and the memory is this module\'s again');
    is(ImgpixConsumer::let_meta_go(), 1, 'and given back a second time, nothing happens');
    is(Image::Pixels::_allocator_live(), 0, 'to the memory either');
    Image::Pixels::_allocator_restore();
}

# ---- memory that runs out ---------------------------------------------------------------

{
    my (@wrong, @held, $ran_out);
    for my $name (qw(png-all.png jpeg-all.jpg gif-all.gif webp-all.webp png-text.png jpeg-icc-pieces.jpg)) {
        my $path  = "t/data/meta/$name";
        my $bytes = slurp($path);
        for my $way ([ meta => sub { (ImgpixConsumer::meta($bytes))[ 0 .. 2 ] } ], [ meta_file => sub { my @got = ImgpixConsumer::meta_file($path, 1); @got[ 0 .. 2 ], "why $got[3]" } ]) {
            my ($by, $call) = @$way;
            Image::Pixels::_allocator_hook(-1);
            my @whole = $call->();
            my ($calls, $live) = (Image::Pixels::_allocator_calls(), Image::Pixels::_allocator_live());
            Image::Pixels::_allocator_restore();
            push @held, "$name by $by, read whole: $live" if $live != 0;
            for my $room (0 .. $calls - 1) {
                Image::Pixels::_allocator_hook($room);
                my @got  = $call->();
                my $left = Image::Pixels::_allocator_live();
                Image::Pixels::_allocator_restore();
                $ran_out++;
                push @wrong, "$name by $by after $room: @{[ map { $_ // 'undef' } @got ]}" unless $got[0] == $E{MEMORY} && !defined $got[1] && $got[2] && ($got[3] // 'why 0') eq 'why 0';
                push @held, "$name by $by after $room: $left" if $left != 0;
            }
            Image::Pixels::_allocator_hook($calls);
            my @again = $call->();
            Image::Pixels::_allocator_restore();
            push @wrong, "$name by $by with memory for all $calls" if flat(\@again) ne flat(\@whole);
        }
    }
    is_deeply(\@wrong, [], "six files, asked of from C with memory that ran out $ran_out times, are answered each time that there was none, with a structure of nothing and no reason of the system's");
    is_deeply(\@held, [], 'and each time nothing is left held');
    cmp_ok($ran_out, '>=', 60, 'which is often enough to have been tried');
}

# ---- encode_meta ------------------------------------------------------------------------

sub how {
    my ($format, %with) = @_;
    return pack 'L l l L C4', 20, $format, $with{quality} // 0, $with{flags} // 0, 0, 0, 0, 0;
}
my $no_bytes = 'null 0';
sub file_line {
    my ($code, $bytes, $left) = @_;
    return join ' ', $code, defined $bytes ? (length($bytes), Digest::SHA::sha256_hex($bytes)) : 'none', "left $left";
}
my $fitting = $number{IMGPIX_ABI_HOW_FITTING};
is($fitting, 4, 'the flag that says to leave out what does not fit is the third bit');

{
    # Every file of the corpus that is drawn and says something, written as
    # each of the five kinds: with the flag, as encode from Perl writes
    # what rides along in a picture, and without it, as encode from Perl
    # writes what is asked for by name, or refuses it.
    my (@carried, @named, %refused, $written);
    for my $path (grep { m{/meta/} } @files) {
        my $picture = Image::Pixels::decode_file($path) or next;
        my $said    = delete $picture->{meta};
        next unless %$said;
        my @is = @{$picture}{qw(rgba width height)};
        for my $kind (qw(png jpeg gif webp bmp)) {
            my $ours = Image::Pixels::encode({ %$picture, meta => $said }, format => $kind);
            push @carried, "$path as a $kind" if file_line(ImgpixConsumer::encode_meta(@is, how($KIND{$kind}, flags => $fitting), $said)) ne file_line($E{OK}, $ours, $no_bytes);
            my $strict = eval { Image::Pixels::encode($picture, format => $kind, meta => $said) };
            $refused{$kind}++ unless defined $strict;
            my $want = defined $strict ? file_line($E{OK}, $strict, $no_bytes) : join(' ', $E{ARGUMENT}, 'none', "left $no_bytes");
            push @named, "$path as a $kind" if file_line(ImgpixConsumer::encode_meta(@is, how($KIND{$kind}), $said)) ne $want;
            $written++;
        }
    }
    is_deeply(\@carried, [], "encode_meta from C, with the flag, writes each of $written files in the bytes encode from Perl writes for a picture that the same things ride along in");
    is_deeply(\@named, [], 'and without the flag, in the bytes encode from Perl writes for the same things asked for by name, and where Perl refuses them it refuses, and leaves no bytes');
    cmp_ok($refused{$_} // 0, '>=', 5, "which for a $_ it did $refused{$_} times") for qw(gif webp bmp);

    my $two   = pack 'C8', 0x10, 0x20, 0x30, 0xFF, 0x40, 0x50, 0x60, 0x80;
    my %dots  = (width => 2, height => 1, rgba => $two);
    my @plain = grep { file_line(ImgpixConsumer::encode_meta($two, 2, 1, how($KIND{$_}), undef)) ne file_line($E{OK}, Image::Pixels::encode(\%dots, format => $_), $no_bytes) } qw(png jpeg gif webp bmp);
    is_deeply(\@plain, [], 'with a NULL for what is to be said, each of the five kinds is the file encode writes');
    @plain = grep { file_line(ImgpixConsumer::encode_meta($two, 2, 1, how($KIND{$_}), {})) ne file_line($E{OK}, Image::Pixels::encode(\%dots, format => $_), $no_bytes) } qw(png jpeg gif webp bmp);
    is_deeply(\@plain, [], 'and so it is with a structure that holds nothing, a BMP among them');
    is(file_line(ImgpixConsumer::encode_meta($two, 2, 1, how($KIND{jpeg}, quality => 30, flags => 1 | $fitting), { exif => $block })),
        file_line($E{OK}, Image::Pixels::encode({ %dots, meta => { exif => $block } }, format => 'jpeg', quality => 30, colour => 'full'), $no_bytes),
        'the settings of a JPEG are what they are with something said beside the pixels');
    is(file_line(ImgpixConsumer::encode_meta($two, 2, 1, how($KIND{png}, flags => 8), { exif => $block })), join(' ', $E{ARGUMENT}, 'none', "left $no_bytes"), 'and a flag with no name is still refused');
    is(file_line(ImgpixConsumer::encode_meta($two, 2, 1, how($KIND{png}), { text => [ { text => 'no keyword' } ] })), join(' ', $E{ARGUMENT}, 'none', "left $no_bytes"),
        'a piece of text with no keyword is filed under nothing, which no kind can do: what it is filed under is for the consumer to say');
    is(file_line(ImgpixConsumer::encode_meta($two, 2, 1, how($KIND{png}), { text => [ { keyword => 'Comment', text => 'a keyword' } ] })),
        file_line($E{OK}, Image::Pixels::encode(\%dots, format => 'png', meta => { text => [ { text => 'a keyword' } ] }), $no_bytes), 'as Perl says Comment for it');
}

# ---- encode_file_meta --------------------------------------------------------------------

{
    my $out     = File::Temp::tempdir(CLEANUP => 1);
    my $picture = Image::Pixels::decode($all);
    my $said    = delete $picture->{meta};
    my @is      = @{$picture}{qw(rgba width height)};
    for my $kind (qw(png jpeg gif webp bmp)) {
        my $to = File::Spec->catfile($out, "said.$kind");
        is_deeply([ ImgpixConsumer::encode_file_meta($to, @is, how($KIND{unknown}, flags => $fitting), $said, 1), slurp($to) ],
            [ $E{OK}, 0, Image::Pixels::encode({ %$picture, meta => $said }, format => $kind) ], "encode_file_meta writes a $kind, named by the ending of its path, that says what the kind holds");
    }
    my $refused = File::Spec->catfile($out, 'refused.bmp');
    is_deeply([ ImgpixConsumer::encode_file_meta($refused, @is, how($KIND{bmp}), $said, 1) ], [ $E{ARGUMENT}, 0 ], 'without the flag, what a BMP cannot hold is the caller\'s mistake, with no reason of the system\'s');
    ok(!-e $refused, 'and no file is made');
    my $nowhere = File::Spec->catfile($out, 'no-such-directory', 'said.png');
    is_deeply([ ImgpixConsumer::encode_file_meta($nowhere, @is, how($KIND{png}), $said, 1) ], [ $E{WRITE}, Errno::ENOENT ], 'in a directory that is not there it could not be written, for the system\'s reason');

    Image::Pixels::_allocator_hook(-1);
    ImgpixConsumer::encode_file_meta(File::Spec->catfile($out, 'said.png'), @is, how($KIND{png}), $said, 1);
    my ($calls, $live) = (Image::Pixels::_allocator_calls(), Image::Pixels::_allocator_live());
    Image::Pixels::_allocator_restore();
    is($live, 0, "and what it asked for to write one, in $calls askings, is all given back");
    my (@wrong, @held);
    for my $room (0 .. $calls - 1) {
        Image::Pixels::_allocator_hook($room);
        my @got  = ImgpixConsumer::encode_file_meta(File::Spec->catfile($out, 'starved.png'), @is, how($KIND{png}), $said, 1);
        my $left = Image::Pixels::_allocator_live();
        Image::Pixels::_allocator_restore();
        push @wrong, "after $room: @got" unless "@got" eq "$E{MEMORY} 0" && !-e File::Spec->catfile($out, 'starved.png');
        push @held, "after $room: $left" if $left != 0;
    }
    is_deeply(\@wrong, [], "with memory that ran out at each of those askings in turn, the answer was that there was none, and no file was made");
    is_deeply(\@held, [], 'and nothing was left held');
}

# ---- exif ----------------------------------------------------------------------------------

# What the structure holds, as the hash exif gives from Perl: each thing
# that is there under its name, one number over another divided, a place as
# its degrees, and a text as the bytes of the block it points into.
sub as_perl {
    my ($block, %read) = @_;
    my %units = (1 => 'none', 2 => 'inch', 3 => 'centimetre');
    my %tags;
    $tags{$_} = $read{$_} for grep { $read{$_} } qw(orientation iso pixel_width pixel_height);
    $tags{resolution_unit} = $units{ $read{resolution_unit} } if $read{resolution_unit};
    for my $name (qw(x_resolution y_resolution exposure_time f_number focal_length altitude)) {
        my ($over, $under) = @{ $read{$name} };
        $tags{$name} = ($name eq 'altitude' && $read{below} ? -1 : 1) * $over / $under if $under;
    }
    for my $place ([ latitude => 'south' ], [ longitude => 'west' ]) {
        my ($name, $other_way) = @$place;
        my @three = @{ $read{$name} };
        next unless $three[1];
        my $degrees = $three[0] / $three[1] + $three[2] / $three[3] / 60 + $three[4] / $three[5] / 3600;
        $tags{$name} = $read{$other_way} ? -$degrees : $degrees;
    }
    for my $name (qw(make model software date date_original date_digitized artist copyright description lens)) {
        my ($at, $len) = @{ $read{$name} };
        $tags{$name} = substr $block, $at, $len if $len;
    }
    return \%tags;
}
sub numbered { my ($tags) = @_; return join ' | ', map { "$_=" . ($tags->{$_} =~ /\A-?\d+\.\d+\z/ ? sprintf('%.12g', $tags->{$_}) : $tags->{$_}) } sort keys %$tags }

{
    my (@wrong, %blocks);
    for my $path (@files) {
        my $said = Image::Pixels::metadata(slurp($path)) or next;
        $blocks{ $said->{exif} } //= $path if defined $said->{exif};
    }
    my $read = 0;
    for my $held (sort { $blocks{$a} cmp $blocks{$b} } keys %blocks) {
        for my $given ($held, "Exif\0\0$held") {
            my $perl = Image::Pixels::exif($given);
            my ($code, %got) = ImgpixConsumer::exif($given);
            my $want = defined $perl ? "$E{OK} " . numbered($perl) : $E{IMAGE} . ' ' . numbered({});
            $read++ if defined $perl && %$perl;
            push @wrong, "$blocks{$held}: $code " . numbered(as_perl($given, %got)) . " and not $want" if "$code " . numbered(as_perl($given, %got)) ne $want;
        }
    }
    cmp_ok(scalar(keys %blocks), '>=', 40, scalar(keys %blocks) . ' Exif blocks are found in the files of the four lists, many of them wrong in one way');
    is_deeply(\@wrong, [], 'and exif from C reads out of each what exif reads from Perl, with and without the six bytes of a JPEG before it, and refuses what Perl gives undef for');
    cmp_ok($read, '>=', 40, "$read of those readings found something");

    my ($code, %got) = ImgpixConsumer::exif(Image::Pixels::metadata_file('t/data/meta/jpeg-exif-south.jpg')->{exif});
    is(join(' ', $code, @got{qw(orientation resolution_unit iso south west below)}, "@{ $got{latitude} }", "@{ $got{altitude} }"), "$E{OK} 3 3 400 1 0 1 33 1 5142 100 0 1 3 2",
        'a block from south of the line and under the sea is read as the numbers it holds, with a 1 for south and a 1 for below');
    ($code, %got) = ImgpixConsumer::exif('not a block');
    is($code, $E{IMAGE}, 'what is no block is refused');
    is_deeply([ grep { ref $got{$_} ? grep { $_ } @{ $got{$_} } : $got{$_} } keys %got ], [], 'and leaves a structure that is all noughts');
}

# ---- exif_turn ------------------------------------------------------------------------------

{
    my $held = Image::Pixels::metadata_file('t/data/meta/jpeg-exif.jpg')->{exif};
    my (@wrong, @found);
    for my $way (1 .. 8) {
        my ($code, $turned, $found) = ImgpixConsumer::exif_turn($held, $way, 1);
        push @wrong, "turned $way" unless $code == $E{OK} && $turned eq Image::Pixels::exif_turned($held, $way);
        push @found, $found;
    }
    is_deeply(\@wrong, [], 'exif_turn from C writes each of the eight ways into a block, in place, as exif_turned gives the block from Perl');
    is_deeply(\@found, [ (1) x 8 ], 'and says each time that it found the entry');
    is_deeply([ ImgpixConsumer::exif_turn($held, 3, 0) ], [ $E{OK}, Image::Pixels::exif_turned($held, 3), -1 ], 'with nowhere to say so, it writes the way all the same');

    my $unsaid = "MM\x00\x2A" . pack('N n', 8, 0) . pack('N', 0);
    is_deeply([ ImgpixConsumer::exif_turn($unsaid, 1, 1) ], [ $E{OK}, $unsaid, 0 ], 'a block that says nothing of how the picture is turned is left as it is, and that no entry was found is said');
    is_deeply([ ImgpixConsumer::exif_turn($unsaid, 6, 1) ], [ $E{OK}, $unsaid, 0 ], 'whatever way was asked for: an entry is not added');
    is_deeply([ ImgpixConsumer::exif_turn('not a block', 1, 1) ], [ $E{IMAGE}, 'not a block', 0 ], 'what is no block is refused and is left as it is');
    is_deeply([ ImgpixConsumer::exif_turn($held, 9, 1) ], [ $E{ARGUMENT}, $held, 0 ], 'and so is a block that is to be turned a way that is none');
}

is(Image::Pixels::_allocator_live(), 0, 'and when all of it is done, nothing of this module\'s is still held');

done_testing;
