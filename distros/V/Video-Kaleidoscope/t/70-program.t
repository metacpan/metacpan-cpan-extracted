#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Config;
use Cwd ();
use File::Basename ();
use File::Spec ();
use File::Temp ();
use Video::Kaleidoscope qw(kaleidoscope);
use Video::Kaleidoscope::CLI ();

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, 'written-files.pl'));

my $program = File::Spec->catfile($here, File::Spec->updir, 'bin', 'kaleidoscope');
$program = File::Spec->catfile($here, File::Spec->updir, 'blib', 'script', 'kaleidoscope') unless -f $program;
plan skip_all => 'the program is not beside the tests' unless -f $program;

my $dir = File::Temp::tempdir(CLEANUP => 1);
my $cwd = Cwd::getcwd();
my @inc = map { "-I$_" } grep { !ref } map { File::Spec->rel2abs($_) } @INC;
sub path { File::Spec->catfile($dir, @_) }
sub left { opendir my $d, $dir or die $!; my @left = sort grep { !/^\.\.?$/ && !/^(?:out|err)\.txt$/ } readdir $d; closedir $d; @left }

# The program run as a program, in the directory of the test's own, with
# its standard output and standard error each in a file: never a terminal.
sub run {
    my (@arguments) = @_;
    my $pid = fork;
    die "cannot fork: $!" unless defined $pid;
    if (!$pid) {
        chdir $dir or die "cannot go to $dir: $!";
        open STDIN, '<', File::Spec->devnull or die $!;
        open STDOUT, '>', 'out.txt' or die $!;
        open STDERR, '>', 'err.txt' or die $!;
        exec { $^X } $^X, @inc, $program, @arguments or die "cannot run $^X: $!";
    }
    waitpid $pid, 0;
    my %ran = (exit => $? >> 8, signal => $? & 127);
    for my $name (qw(out err)) {
        open my $fh, '<:raw', path("$name.txt") or die $!;
        local $/;
        $ran{$name} = <$fh>;
        close $fh;
    }
    return \%ran;
}

my @colours = qw(ff0044 ffd400 0b3d91);
my @small = qw(--size 64 --seconds 1);

# In a pipe: the file is written, nothing is played, and standard output
# holds no escape code.
{
    my $ran = run('--seed', 'tulip', '--out', 'tulip.mp4', @small, @colours);
    is($ran->{exit}, 0, 'the program exits 0') or diag $ran->{err};
    is($ran->{err}, '', 'with nothing on standard error');
    ok(-s path('tulip.mp4'), 'the file is written');
    unlike($ran->{out}, qr/[\x00-\x09\x0b-\x1f\x7f]/, 'and standard output holds no escape code or other control');
    my @lines = split /\n/, $ran->{out};
    is(scalar @lines, 2, 'it says two lines');
    my $shapes = kaleidoscope(colours => [ map { "#$_" } @colours ], seed => 'tulip', size => 64, seconds => 1)->about->{shapes};
    like($lines[0], qr/\Aseed tulip: two mirrors at 180\/10 degrees, 20 copies, $shapes shapes, 3 colours, 30 frames of 64 by 64\z/, 'the first is what the seed chose');
    is($lines[1], 'tulip.mp4: 30 frames, ' . (-s path('tulip.mp4')) . ' bytes', 'and the last is the path and its size');

    # The file is the library's for the same colours, seed and settings.
    my ($digest) = WrittenFiles::digest(path('library.mp4'), colours => [ map { "#$_" } @colours ], seed => 'tulip', size => 64, seconds => 1);
    is(WrittenFiles::digest_of(path('tulip.mp4')), $digest, 'the file is the one the library writes for the same colours, seed and settings');
}

# The settings.
{
    my $ran = run('--seed=tulip', '--out=set.mp4', '--size=32', '--rate=30000/1001', '--seconds=2', '--quality=40', '--no-play', @colours);
    is($ran->{exit}, 0, 'options may have their values after an equals sign') or diag $ran->{err};
    my ($digest) = WrittenFiles::digest(path('library.mp4'), colours => \@colours, seed => 'tulip', size => 32, rate => [ 30000, 1001 ], seconds => 2, quality => 40);
    is(WrittenFiles::digest_of(path('set.mp4')), $digest, 'and every setting is the library\'s');
    like($ran->{out}, qr/59 frames of 32 by 32/, 'which here is 59 frames of 32');
    $ran = run('--out', 'dashes.mp4', '--seed', 'tulip', @small, '--', @colours);
    is($ran->{exit}, 0, 'two dashes end the options') or diag $ran->{err};
    is(WrittenFiles::digest_of(path('dashes.mp4')), WrittenFiles::digest_of(path('tulip.mp4')), 'and the colours after them are the colours');
    $ran = run(@colours, '--seed', 'tulip', @small, '--out', 'after.mp4');
    is(WrittenFiles::digest_of(path('after.mp4')), WrittenFiles::digest_of(path('tulip.mp4')), 'options may come after the colours');
}

# With no --out the file is kaleidoscope.mp4. With no --seed one is made
# and printed, and given back it makes the same file.
{
    my $ran = run(@small, @colours);
    is($ran->{exit}, 0, 'with no seed and no path the program exits 0') or diag $ran->{err};
    ok(-s path('kaleidoscope.mp4'), 'and writes kaleidoscope.mp4');
    my ($seed) = $ran->{out} =~ /\Aseed ([0-9a-f]{8}): /;
    ok(defined $seed, 'it says the seed it made') or diag $ran->{out};
    rename path('kaleidoscope.mp4'), path('first.mp4') or die $!;
    $ran = run('--seed', $seed // 'none', @small, @colours);
    is(WrittenFiles::digest_of(path('kaleidoscope.mp4')), WrittenFiles::digest_of(path('first.mp4')), 'and the seed given back makes the same file');
    like($ran->{out}, qr/\Aseed \Q$seed\E: /, 'under the same seed');
}

# Colours with and without their #.
{
    run('--seed', 'tulip', '--out', 'hash.mp4', @small, '#f04', '#ffd400', '#0b3d91');
    is(WrittenFiles::digest_of(path('hash.mp4')), WrittenFiles::digest_of(path('tulip.mp4')), 'a colour written #f04 and one written ff0044 are the same');
    run('--seed', 'tulip', '--out', 'short.mp4', @small, 'f04', 'FFD400', '0B3D91');
    is(WrittenFiles::digest_of(path('short.mp4')), WrittenFiles::digest_of(path('tulip.mp4')), 'and so is f04, and letters of either size');
}

# --check.
{
    my $ran = run('--seed', 'amber', '--out', 'checked.mp4', '--no-play', '--check', @small, @colours);
    is($ran->{exit}, 0, '--no-play --check exits 0') or diag $ran->{err};
    my @lines = split /\n/, $ran->{out};
    is(scalar @lines, 4, 'and says four lines');
    like($lines[1], qr/\Acheck one, the mirrors: held\. 3 frames, \d+ pixels each held to its image in every mirror, 0 differ\z/, 'one that check one held');
    like($lines[2], qr/\Acheck two, the decoder: held\. 30 frames read back, 30 of them exact, the furthest \d+\.\d\d from the frame drawn where 45\.00 is allowed\z/, 'and one that check two held');
    ok(-s path('checked.mp4'), 'and the file is there');

    # A loop of one frame and of two is checked at each frame it has, once.
    $ran = run('--seed', 'amber', '--out', 'one.mp4', '--check', '--size', '32', '--rate', '1', '--seconds', '1', @colours);
    like($ran->{out}, qr/^check one, the mirrors: held\. 1 frames, /m, 'a loop of one frame has check one made of its one frame') or diag $ran->{err};
    like($ran->{out}, qr/^check two, the decoder: held\. 1 frames read back, 1 of them exact, /m, 'and check two of the same');
    $ran = run('--seed', 'amber', '--out', 'two.mp4', '--check', '--size', '32', '--rate', '25', '--seconds', '1', @colours);
    like($ran->{out}, qr/25 frames of 32 by 32/, 'a rate that is one number is that many frames a second');
    $ran = run('--seed', 'amber', '--out', 'two.mp4', '--check', '--size', '32', '--rate', '2', '--seconds', '1', @colours);
    like($ran->{out}, qr/^check one, the mirrors: held\. 2 frames, /m, 'and a loop of two frames has it made of two');
    is($ran->{exit}, 0, 'and exits 0');
}

# --about.
{
    my $before = join ' ', left();
    my $ran = run('--about', '--seed', 'amber', '--size', '96', @colours);
    is($ran->{exit}, 0, '--about exits 0') or diag $ran->{err};
    is(join(' ', left()), $before, 'and writes no file');
    my $about = kaleidoscope(colours => \@colours, seed => 'amber', size => 96)->about;
    my $want = join '', "seed amber\n", map { "$_ " . (ref $about->{$_} ? "@{ $about->{$_} }" : $about->{$_}) . "\n" } sort keys %$about;
    is($ran->{out}, $want, 'it prints what about holds, a name and a value a line');
}

# A chain of seeds, each with a length of its own, blended into the next.
{
    my $ran = run('--seed', 'tulip', '--seed', 'amber', '--seed', 'glass', '--seconds', '1,2,1', '--blend', '1', '--size', '32', '--out', 'chain.mp4', '--check', @colours);
    is($ran->{exit}, 0, 'a chain of three seeds is written, and the program exits 0') or diag $ran->{err};
    my @lines = split /\n/, $ran->{out};
    is(scalar @lines, 7, 'it says seven lines');
    like($lines[0], qr/\Aseed tulip: two mirrors at 180\/10 degrees, 20 copies, \d+ shapes, 30 frames\z/, 'what the first seed chose, and its frames');
    like($lines[1], qr/\Aseed amber: .*, \d+ shapes, 60 frames\z/, 'what the second chose');
    like($lines[2], qr/\Aseed glass: .*, \d+ shapes, 30 frames\z/, 'what the third chose');
    is($lines[3], '3 seeds, 3 colours, 120 frames of 32 by 32, each seed blended into the next over 1 second', 'and the whole of it');
    like($lines[4], qr/\Acheck one, the mirrors: held\. /, 'check one holds on it');
    like($lines[5], qr/\Acheck two, the decoder: held\. 120 frames read back, 120 of them exact, /, 'and check two');
    my ($digest) = WrittenFiles::digest(path('library-chain.mp4'), colours => \@colours, seeds => [ 'tulip', [ 'amber', 2 ], 'glass' ], seconds => 1, blend => 1, size => 32);
    is(WrittenFiles::digest_of(path('chain.mp4')), $digest, 'the file is the one the library writes for the same chain');

    # One length for every seed, and the blend of a second where none is given.
    $ran = run('--seed', 'tulip', '--seed', 'amber', '--seconds', '2', '--size', '32', '--out', 'even.mp4', @colours);
    like($ran->{out}, qr/^2 seeds, 3 colours, 120 frames of 32 by 32, each seed blended into the next over 1 second$/m, 'one length is the length of every seed');
    ($digest) = WrittenFiles::digest(path('library-chain.mp4'), colours => \@colours, seeds => [ 'tulip', 'amber' ], seconds => 2, size => 32);
    is(WrittenFiles::digest_of(path('even.mp4')), $digest, 'and the file is the library\'s for that chain');
    $ran = run('--seed', 'tulip', '--seed', 'amber', '--seconds', '2', '--blend=2', '--size', '32', '--out', 'slow.mp4', @colours);
    like($ran->{out}, qr/^2 seeds, 3 colours, 120 frames of 32 by 32, each seed blended into the next over 2 seconds$/m, 'a blend of two seconds is said');
    $ran = run('--seed', 'tulip', '--seed', 'amber', '--seconds', '2', '--blend', '0', '--size', '32', '--out', 'cut.mp4', @colours);
    like($ran->{out}, qr/^2 seeds, 3 colours, 120 frames of 32 by 32, each seed cut to the next$/m, 'and a blend of nothing is a cut');
    $ran = run('--seed', 'tulip', '--blend', '0', '--seconds', '1', '--size', '32', '--out', 'one.mp4', @colours);
    is($ran->{exit}, 0, 'a blend may be given for one seed, and is nothing to it') or diag $ran->{err};

    # --about says each seed, and then what each chose.
    $ran = run('--about', '--seed', 'tulip', '--seed', 'amber', '--seconds', '2,3', '--size', '32', @colours);
    my $about = kaleidoscope(colours => \@colours, seeds => [ [ 'tulip', 2 ], [ 'amber', 3 ] ], size => 32)->about;
    my $said = sub { my ($hash, $before) = @_; join '', map { "$before$_ " . (ref $hash->{$_} ? "@{ $hash->{$_} }" : $hash->{$_}) . "\n" } grep { $_ ne 'parts' } sort keys %$hash };
    is($ran->{out}, "seed tulip\nseed amber\n" . $said->($about, '') . $said->($about->{parts}[0], 'seed tulip ') . $said->($about->{parts}[1], 'seed amber '),
        '--about of a chain names each seed, says the whole, and then what each seed chose');
    is($about->{seeds}, 2, 'which is two seeds');
}

# A frame that is not square: --size as a width and a height, or --width
# and --height.
{
    my $ran = run('--seed', 'tulip', '--size', '96x64', '--seconds', '1', '--out', 'wide.mp4', '--check', @colours);
    is($ran->{exit}, 0, 'a size of 96x64 is written, and the program exits 0') or diag $ran->{err};
    like($ran->{out}, qr/\Aseed tulip: .*, 30 frames of 96 by 64\n/, 'it says 96 by 64');
    like($ran->{out}, qr/^check one, the mirrors: held\. 3 frames, 12288 pixels each /m, 'check one holds over 96 times 64 pixels in each of its two mirrors');
    like($ran->{out}, qr/^check two, the decoder: held\. 30 frames read back, 30 of them exact, /m, 'and check two');
    my ($digest) = WrittenFiles::digest(path('library-wide.mp4'), colours => \@colours, seed => 'tulip', width => 96, height => 64, seconds => 1);
    is(WrittenFiles::digest_of(path('wide.mp4')), $digest, 'the file is the one the library writes 96 wide and 64 high');
    $ran = run('--seed', 'tulip', '--width', '96', '--height=64', '--seconds', '1', '--out', 'named.mp4', @colours);
    is(WrittenFiles::digest_of(path('named.mp4')), $digest, '--width and --height write the same file');
    $ran = run('--seed', 'tulip', '--size', '64', '--width', '96', '--seconds', '1', '--out', 'both.mp4', @colours);
    is(WrittenFiles::digest_of(path('both.mp4')), $digest, 'and so do a size and a width, the size being the height');
    $ran = run('--seed', 'tulip', '--height', '96', '--size', '64x64', '--seconds', '1', '--out', 'square.mp4', @colours);
    like($ran->{out}, qr/, 30 frames of 64 by 64\n/, 'a size of two numbers is both the width and the height, whatever else was said');
    $ran = run('--about', '--seed', 'tulip', '--size', '96x64', @colours);
    like($ran->{out}, qr/^height 64\n(?:.*\n)*size 64\n(?:.*\n)*width 96\n/m, '--about says the width, the height and the size');
    $ran = run('--seed', 'tulip', '--size', '96x63', '--seconds', '1', '--out', 'odd.mp4', @colours);
    is($ran->{exit}, 1, 'a height that is odd is refused, and the program exits 1');
    like($ran->{err}, qr/\Akaleidoscope: height is an even whole number from 16 to 4096\n/, 'in the library\'s words');
}

# --help and --version.
{
    my $ran = run('--help');
    is($ran->{exit}, 0, '--help exits 0');
    like($ran->{out}, qr/\Ausage: kaleidoscope /, 'and prints the usage on standard output');
    like($ran->{out}, qr/--\Q$_\E\b/, "which names --$_") for qw(seed out size rate seconds quality no-play check about help version);
    is($ran->{err}, '', 'and nothing on standard error');
    $ran = run('--version');
    is($ran->{out}, "kaleidoscope $Video::Kaleidoscope::VERSION\n", '--version prints the version');
    is($ran->{exit}, 0, 'and exits 0');
}

# Arguments that are wrong: 2, and the usage on standard error.
{
    my $before = join ' ', left();
    for my $case (
        [ 'no colours', [ '--seed', 'x' ], qr/\Akaleidoscope: give from 2 to 16 colours\n/ ],
        [ 'one colour', [ 'fff' ], qr/\Akaleidoscope: give from 2 to 16 colours\n/ ],
        [ 'seventeen colours', [ ('fff') x 17 ], qr/\Akaleidoscope: give from 2 to 16 colours\n/ ],
        [ 'an option that is not known', [ '--loud', @colours ], qr/\Akaleidoscope: there is no option --loud\n/ ],
        [ 'a short option', [ '-s', 'x', @colours ], qr/\Akaleidoscope: there is no option -s\n/ ],
        [ 'a size that is no number', [ '--size', 'large', @colours ], qr/\Akaleidoscope: --size takes a whole number, or a width and a height with an x between\n/ ],
        [ 'a size under nought', [ '--size', '-64', @colours ], qr/\Akaleidoscope: --size takes a whole number, or a width and a height with an x between\n/ ],
        [ 'a size of nothing', [ '--size', '', @colours ], qr/\Akaleidoscope: --size takes a whole number, or a width and a height with an x between\n/ ],
        [ 'a size of eleven digits', [ '--size', '12345678901', @colours ], qr/\Akaleidoscope: --size takes a whole number, or a width and a height with an x between\n/ ],
        [ 'a size with no height', [ '--size', '96x', @colours ], qr/\Akaleidoscope: --size takes a whole number, or a width and a height with an x between\n/ ],
        [ 'a size with no width', [ '--size', 'x64', @colours ], qr/\Akaleidoscope: --size takes a whole number, or a width and a height with an x between\n/ ],
        [ 'a size of three numbers', [ '--size', '96x64x32', @colours ], qr/\Akaleidoscope: --size takes a whole number, or a width and a height with an x between\n/ ],
        [ 'a width that is a word', [ '--width', 'wide', @colours ], qr/\Akaleidoscope: --width takes a whole number\n/ ],
        [ 'a height that is a fraction', [ '--height', '64.5', @colours ], qr/\Akaleidoscope: --height takes a whole number\n/ ],
        [ 'a rate over nothing', [ '--rate', '30/', @colours ], qr/\Akaleidoscope: --rate takes a whole number, or two with a stroke between\n/ ],
        [ 'seconds that are a fraction', [ '--seconds', '1.5', @colours ], qr/\Akaleidoscope: --seconds takes a whole number, or one for each seed with commas between\n/ ],
        [ 'a length that is a word among lengths', [ '--seed', 'a', '--seed', 'b', '--seconds', '1,long', @colours ], qr/\Akaleidoscope: --seconds takes a whole number, or one for each seed with commas between\n/ ],
        [ 'a length missing among lengths', [ '--seed', 'a', '--seed', 'b', '--seconds', '1,', @colours ], qr/\Akaleidoscope: --seconds takes a whole number, or one for each seed with commas between\n/ ],
        [ 'three lengths for two seeds', [ '--seed', 'a', '--seed', 'b', '--seconds', '1,2,3', @colours ], qr/\Akaleidoscope: --seconds takes one number, or one for each seed\n/ ],
        [ 'two lengths for one seed', [ '--seed', 'a', '--seconds', '1,2', @colours ], qr/\Akaleidoscope: --seconds takes one number, or one for each seed\n/ ],
        [ 'a blend that is a word', [ '--seed', 'a', '--seed', 'b', '--blend', 'slow', @colours ], qr/\Akaleidoscope: --blend takes a whole number\n/ ],
        [ 'a rate of three numbers', [ '--rate', '30/1/1', @colours ], qr/\Akaleidoscope: --rate takes a whole number, or two with a stroke between\n/ ],
        [ 'a quality with nothing after it', [ @colours, '--quality' ], qr/\Akaleidoscope: --quality needs a value\n/ ],
        [ 'a flag with a value', [ '--check=yes', @colours ], qr/\Akaleidoscope: --check takes no value\n/ ],
        [ 'a path of nothing', [ '--out', '', @colours ], qr/\Akaleidoscope: --out needs a value\n/ ],
    ) {
        my ($what, $arguments, $words) = @$case;
        my $ran = run(@$arguments);
        is($ran->{exit}, 2, "$what: the program exits 2");
        like($ran->{err}, $words, 'says what is wrong');
        like($ran->{err}, qr/\nusage: kaleidoscope /, 'and then the usage, on standard error');
        is($ran->{out}, '', 'with nothing on standard output');
    }
    is(join(' ', left()), $before, 'and none of them writes a file');
}

# What is refused: 1, with the words and no line number.
{
    my $before = join ' ', left();
    my $ran = run('--seed', 'x', @small, 'nonsense', 'fff');
    is($ran->{exit}, 1, 'nonsense as a colour: the program exits 1');
    is($ran->{err}, "kaleidoscope: \"nonsense\" is not a colour. Write one as #rgb or #rrggbb\n", 'with words that name it, and no file or line after them');
    $ran = run('--seed', 'x', '--size', '17', @colours);
    is($ran->{exit}, 1, 'a size that is odd: 1');
    is($ran->{err}, "kaleidoscope: size is an even whole number from 16 to 4096\n", 'in the words of the module');
    $ran = run('--seed', 'x', '--quality', '500', @colours);
    is($ran->{err}, "kaleidoscope: quality is a whole number from 1 to 100\n", 'and so a quality of 500');
    $ran = run('--seed', 'x', '--out', File::Spec->catfile('no', 'such', 'x.mp4'), @small, @colours);
    is($ran->{exit}, 1, 'a path into a directory that is not there: 1');
    like($ran->{err}, qr/\Akaleidoscope: no.such.x\.mp4 could not be written: \S[^\n]*\n\z/, 'with the system\'s reason');
    unlike($ran->{err}, qr/ line \d+/, 'and no line number');
    is(join(' ', left()), $before, 'and nothing is left behind');
}

# run is a function that answers the exit code, and may be called more
# than once in a process.
{
    chdir $dir or die $!;
    open my $keep_out, '>&', \*STDOUT or die $!;
    open my $keep_err, '>&', \*STDERR or die $!;
    open STDOUT, '>', 'out.txt' or die $!;
    open STDERR, '>', 'err.txt' or die $!;
    my @codes = (
        Video::Kaleidoscope::CLI::run('--seed', 'tulip', '--out', 'called.mp4', @small, @colours),
        Video::Kaleidoscope::CLI::run('--nothing'),
        Video::Kaleidoscope::CLI::run('--seed', 'tulip', @small, 'nonsense', 'fff'),
        Video::Kaleidoscope::CLI::run("--seed", "\x{263A}", @small, @colours),
        Video::Kaleidoscope::CLI::run('--seed', 'tulip', '--out', 'again.mp4', @small, @colours),
    );
    # What is no argument of a program at all.
    my @wrong = do {
        no warnings;
        map { Video::Kaleidoscope::CLI::run(@$_) } [ undef, @colours ], [ [], @colours ], [ "\x{263A}", @colours ], [ "ff\0ff", @colours ], [ '--seed', undef, @colours ], [ '--out', {}, @colours ];
    };
    # A death that is not this module's own is printed as it was given:
    # with no place after it, and with a place that is no place.
    my @handled;
    for my $words ("refused by a handler\n", "stopped at once\n", "said at nowhere line by line\n") {
        local $SIG{__DIE__} = sub { die $words };
        open STDERR, '>', 'handled.txt' or die $!;
        push @handled, Video::Kaleidoscope::CLI::run('--seed', 'tulip', @small, 'nonsense', 'fff');
        open STDERR, '>', 'err.txt' or die $!;
        open my $in, '<', 'handled.txt' or die $!;
        push @handled, do { local $/; <$in> };
        close $in;
    }
    open STDOUT, '>&', $keep_out or die $!;
    open STDERR, '>&', $keep_err or die $!;
    chdir $cwd or die $!;
    is_deeply(\@codes, [ 0, 2, 1, 2, 0 ], 'run answers 0, 2, 1, 2 and 0 for five askings in one process');
    is_deeply(\@wrong, [ (2) x 6 ], 'and 2 for an argument that is undef, a reference, a character above 255 or has a zero byte in it');
    is_deeply(\@handled, [ 1, "refused by a handler\n", 1, "stopped at once\n", 1, "said at nowhere line by line\n" ],
        'a death that carries no place of its own is printed whole, and the program exits 1');
    is(WrittenFiles::digest_of(path('called.mp4')), WrittenFiles::digest_of(path('tulip.mp4')), 'and writes the file the program writes');
    is(WrittenFiles::digest_of(path('again.mp4')), WrittenFiles::digest_of(path('tulip.mp4')), 'each time');
}

done_testing;
