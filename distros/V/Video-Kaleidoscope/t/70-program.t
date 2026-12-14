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
# Each file is read back as text, so a line ends "\n" here on every system,
# Windows among them, where the program ends its lines the way Windows does.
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
        open my $fh, '<', path("$name.txt") or die $!;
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

# A solid kaleidoscope: --solid, which is also --3d, with its mirrors by
# name and how deep it is seen.
{
    my $ran = run('--solid', '--seed', 'tulip', '--mirrors', 'box', '--out', 'room.mp4', @small, @colours);
    is($ran->{exit}, 0, 'with --solid the program exits 0') or diag $ran->{err};
    is($ran->{err}, '', 'with nothing on standard error');
    is($ran->{out}, "seed tulip: a room of mirrors, the box, 10 solids, 3 colours, 30 frames of 64 by 64\nroom.mp4: 30 frames, " . (-s path('room.mp4')) . " bytes\n",
        'it says the room and how many solids, and then the file');
    my $k = Video::Kaleidoscope::kaleidoscope(colours => [ map { "#$_" } @colours ], seed => 'tulip', solid => 1, mirrors => 'box', size => 64, seconds => 1);
    $k->write(path('module.mp4'));
    is(WrittenFiles::digest_of(path('room.mp4')), WrittenFiles::digest_of(path('module.mp4')), 'which is the file the module writes for the same');
    $ran = run('--3d', '--seed=tulip', '--mirrors=box', '--out', 'three.mp4', @small, @colours);
    is(WrittenFiles::digest_of(path('three.mp4')), WrittenFiles::digest_of(path('room.mp4')), '--3d is --solid');
    $ran = run('--solid', '--seed', 'tulip', '--mirrors', 'box', '--depth', '2', '--out', 'shallow.mp4', @small, @colours);
    is($ran->{exit}, 0, 'with a depth it exits 0');
    isnt(WrittenFiles::digest_of(path('shallow.mp4')), WrittenFiles::digest_of(path('room.mp4')), 'and writes another file');
    $ran = run('--solid', '--about', '--seed', 'tulip', '--mirrors', 'rosette 7 floor', '--depth', '5', @small, @colours);
    like($ran->{out}, qr/\Aseed tulip\nangle 180 7\ncolours 3\ncopies 28\ndepth 5\n(?:.*\n)*mirrors rosette floor\n(?:.*\n)*solid 1\nsolids 10\n/, '--about of a solid rosette says its angle, its copies, its depth and its solids');
    $ran = run('--solid', '--seed', 'tulip', '--mirrors', 'rosette 7 floor', '--out', 'rosette.mp4', @small, @colours);
    like($ran->{out}, qr/\Aseed tulip: two upright mirrors at 180\/7 degrees on a mirror floor, 28 copies, 10 solids, 3 colours, 30 frames of 64 by 64\n/, 'a rosette on a floor says its angle and its copies');
    $ran = run('--solid', '--seed', 'tulip', '--mirrors', 'rosette 4', '--out', 'rosette.mp4', @small, @colours);
    like($ran->{out}, qr/\Aseed tulip: two upright mirrors at 180\/4 degrees, 8 copies, /, 'and one with no floor says none');
    # Flat mirrors by name, and a chain of solid seeds.
    $ran = run('--seed', 'tulip', '--mirrors', '30-60-90', '--out', 'flat.mp4', @small, @colours);
    like($ran->{out}, qr/\Aseed tulip: a 30-60-90 chamber, /, '--mirrors names the mirrors of a flat kaleidoscope too');
    $ran = run('--solid', '--seed', 'tulip', '--seed', 'amber', '--mirrors', 'jewel icosahedron', '--seconds', '1,2', '--rate', '6', '--size', '64', '--out', 'two.mp4', @colours);
    is($ran->{out}, "seed tulip: a room of mirrors, the jewel icosahedron, 10 solids, 6 frames\nseed amber: a room of mirrors, the jewel icosahedron, 6 solids, 12 frames\n"
        . "2 seeds, 3 colours, 18 frames of 64 by 64, each seed blended into the next over 1 second\ntwo.mp4: 18 frames, " . (-s path('two.mp4')) . " bytes\n",
        'a chain of solid seeds says each, and the whole');
    # Both checks on a solid file.
    $ran = run('--solid', '--check', '--seed', 'tulip', '--mirrors', 'prism 60-60-60', '--out', 'checked.mp4', '--size', '48', '--seconds', '1', '--rate', '6', @colours);
    is($ran->{exit}, 0, '--check on a solid kaleidoscope exits 0') or diag $ran->{out};
    like($ran->{out}, qr/^check one, the mirrors: held\. 3 frames, 11520 pixels each held to its image in every mirror, 0 differ\n/m, 'check one holds, each pixel in each of five mirrors');
    like($ran->{out}, qr/^check two, the decoder: held\. 6 frames read back, 6 of them exact, /m, 'and check two');
    # What the module refuses, the program says in the module's words.
    $ran = run('--solid', '--seed', 'tulip', '--mirrors', 'dome', '--out', 'none.mp4', @small, @colours);
    is($ran->{exit}, 1, 'a room there is none of: 1');
    like($ran->{err}, qr/\Akaleidoscope: the mirrors of a solid kaleidoscope are one of box, /, 'in the words of the module');
    ok(!-e path('none.mp4'), 'and no file');
    $ran = run('--seed', 'tulip', '--mirrors', 'box', '--out', 'none.mp4', @small, @colours);
    like($ran->{err}, qr/\Akaleidoscope: mirrors is one of rosette, /, 'as with a room for a flat kaleidoscope');
    $ran = run('--solid', '--seed', 'tulip', '--mirrors', 'box', '--threads', '1', '--out', 'one.mp4', @small, @colours);
    is($ran->{exit}, 0, 'with --threads 1 it exits 0');
    is(WrittenFiles::digest_of(path('one.mp4')), WrittenFiles::digest_of(path('room.mp4')), 'and writes the same file as on every thread the machine has');
    $ran = run('--about', '--seed', 'tulip', '--threads', '3', @small, @colours);
    like($ran->{out}, qr/^threads 3\n/m, '--about says the threads');
    $ran = run('--seed', 'tulip', '--threads', '65', '--out', 'none.mp4', @small, @colours);
    like($ran->{err}, qr/\Akaleidoscope: threads is a whole number from 1 to 64\n/, 'and 65 threads are refused in the module\'s words');
    $ran = run('--solid', '--seed', 'tulip', '--depth', '33', '--out', 'none.mp4', @small, @colours);
    like($ran->{err}, qr/\Akaleidoscope: depth is a whole number from 1 to 32\n/, 'and a depth of 33');
}

# Seen down a tube: --tube, and how long with --length.
{
    my $ran = run('--tube', '--seed', 'tulip', '--mirrors', '60-60-60', '--length', '450', '--out', 'tube.mp4', @small, @colours);
    is($ran->{exit}, 0, 'with --tube the program exits 0') or diag $ran->{err};
    is($ran->{out}, "seed tulip: down a tube 4.50 cells long, its walls a 60-60-60 chamber, 21 shapes, 3 colours, 30 frames of 64 by 64\ntube.mp4: 30 frames, " . (-s path('tube.mp4')) . " bytes\n",
        'it says how long the tube is and what its walls are, and then the file');
    my $k = Video::Kaleidoscope::kaleidoscope(colours => [ map { "#$_" } @colours ], seed => 'tulip', tube => 1, mirrors => '60-60-60', length => 450, size => 64, seconds => 1);
    $k->write(path('module.mp4'));
    is(WrittenFiles::digest_of(path('tube.mp4')), WrittenFiles::digest_of(path('module.mp4')), 'which is the file the module writes for the same');
    $ran = run('--tube', '--seed', 'tulip', '--mirrors', 'rosette 5', '--about', @small, @colours);
    like($ran->{out}, qr/\Aseed tulip\nangle 180 5\n(?:.*\n)*copies 10\ndepth 8\n(?:.*\n)*length \d+\n(?:.*\n)*mirrors rosette\n(?:.*\n)*tube 1\n/, '--about of a tube says its length, its mirrors and that it is one');
    $ran = run('--tube', '--seed', 'tulip', '--mirrors', 'rosette 5', '--out', 'rosette.mp4', @small, @colours);
    like($ran->{out}, qr/\Aseed tulip: down a tube \d\.\d\d cells long, two mirrors at 180\/5 degrees, 21 shapes, /, 'a tube of two mirrors says their angle');
    $ran = run('--tube', '--check', '--seed', 'tulip', '--mirrors', 'rectangle', '--out', 'checked.mp4', '--size', '48', '--seconds', '1', '--rate', '6', @colours);
    like($ran->{out}, qr/^check one, the mirrors: held\. 3 frames, 9216 pixels each held to its image in every mirror, 0 differ\n/m, '--check holds check one in each of four walls');
    like($ran->{out}, qr/^check two, the decoder: held\. /m, 'and check two');
    $ran = run('--tube', '--solid', '--seed', 'tulip', '--out', 'none.mp4', @small, @colours);
    is($ran->{exit}, 1, '--tube with --solid: 1');
    like($ran->{err}, qr/\Akaleidoscope: a seed is solid or is seen down a tube, and not both\n/, 'in the words of the module');
    $ran = run('--seed', 'tulip', '--length', '400', '--out', 'none.mp4', @small, @colours);
    like($ran->{err}, qr/\Akaleidoscope: length is of a seed seen down a tube, and no seed here is one\n/, 'and so is a length with no tube');
    ok(!-e path('none.mp4'), 'and no file');
    unlink map { path($_) } qw(tube.mp4 module.mp4 rosette.mp4 checked.mp4);
}

# What is said in the seed's place: how many, how fast, the eye and its
# lens.
{
    my $ran = run('--seed', 'tulip', '--shapes', '9', '--motion', '2', '--out', 'said.mp4', @small, @colours);
    is($ran->{exit}, 0, 'with --shapes and --motion the program exits 0') or diag $ran->{err};
    like($ran->{out}, qr/\Aseed tulip: .*, 9 shapes, 3 colours, /, 'and says the shapes that were asked for');
    my $k = Video::Kaleidoscope::kaleidoscope(colours => [ map { "#$_" } @colours ], seed => 'tulip', shapes => 9, motion => 2, size => 64, seconds => 1);
    $k->write(path('module.mp4'));
    is(WrittenFiles::digest_of(path('said.mp4')), WrittenFiles::digest_of(path('module.mp4')), 'the file is the one the module writes for the same');
    $ran = run('--solid', '--seed', 'tulip', '--mirrors', 'box', '--solids', '3', '--eye', 'still', '--lens', '150', '--motion', '0', '--about', @small, @colours);
    like($ran->{out}, qr/^eye still\n(?:.*\n)*lens 150\n(?:.*\n)*motion 0\n(?:.*\n)*solids 3\n/m, '--about says the eye, the lens, the motion and the solids that were asked for');
    $ran = run('--solid', '--seed', 'tulip', '--mirrors', 'box', '--solids', '3', '--eye=still', '--lens', '150', '--out', 'still.mp4', @small, @colours);
    like($ran->{out}, qr/\Aseed tulip: a room of mirrors, the box, 3 solids, /, 'and the first line says the solids');
    $ran = run('--solid', '--seed', 'tulip', '--eye', 'hovers', '--out', 'none.mp4', @small, @colours);
    is($ran->{exit}, 1, 'an eye that hovers: 1');
    like($ran->{err}, qr/\Akaleidoscope: eye is still or round\n/, 'in the words of the module');
    $ran = run('--seed', 'tulip', '--solids', '4', '--out', 'none.mp4', @small, @colours);
    like($ran->{err}, qr/\Akaleidoscope: solids is of a solid seed, and no seed here is one\n/, 'as are solids for a flat kaleidoscope');
    ok(!-e path('none.mp4'), 'and no file');
    unlink map { path($_) } qw(said.mp4 module.mp4 still.mp4);
}

# Zooming in: --zoom, with --realms from one seed, or a realm for each seed.
{
    my @quick = qw(--size 64 --seconds 1 --rate 6);
    my $ran = run('--zoom', '--seed', 'tulip', '--realms', '3', '--mirrors', 'rosette 5', '--out', 'zoom.mp4', @quick, @colours);
    is($ran->{exit}, 0, 'with --zoom the program exits 0') or diag $ran->{err};
    is($ran->{out}, join('', map { "seed tulip: realm $_, two mirrors at 180/5 degrees, " . [ 21, 15, 16 ]->[ $_ - 1 ] . " shapes, 6 frames\n" } 1 .. 3)
        . "3 realms, 3 colours, 18 frames of 64 by 64, each realm 4 times the one inside it\nzoom.mp4: 18 frames, " . (-s path('zoom.mp4')) . " bytes\n",
        'it says each realm, how they nest, and then the file') or diag $ran->{out};
    my $k = Video::Kaleidoscope::kaleidoscope(colours => [ map { "#$_" } @colours ], seed => 'tulip', zoom => 1, realms => 3, mirrors => 'rosette 5', size => 64, seconds => 1, rate => 6);
    $k->write(path('module.mp4'));
    is(WrittenFiles::digest_of(path('zoom.mp4')), WrittenFiles::digest_of(path('module.mp4')), 'which is the file the module writes for the same');
    $ran = run('--zoom', '--seed', 'tulip', '--seed', 'amber', '--ratio', '8', '--about', @quick, @colours);
    like($ran->{out}, qr/^ratio 8\n(?:.*\n)*realms 2\n(?:.*\n)*zoom 1\n/m, '--about of two seeds says two realms, the ratio and that it zooms');
    $ran = run('--zoom', '--seed', 'tulip', '--realms', '2', '--about', @quick, @colours);
    like($ran->{out}, qr/\Aseed tulip\n(?:.*\n)*realms 2\n(?:.*\n)*zoom 1\nrealm 1 angle 180 10\n(?:.*\n)*realm 2 begins 6\n(?:.*\n)*realm 2 shapes \d+\n\z/,
        '--about of one seed names the seed once, says the whole, and then each realm by its number');
    $ran = run('--zoom', '--check', '--seed', 'tulip', '--realms', '2', '--out', 'checked.mp4', '--size', '48', '--seconds', '1', '--rate', '6', @colours);
    is($ran->{exit}, 0, '--check on a zoom exits 0') or diag $ran->{out};
    like($ran->{out}, qr/^check one, the mirrors: held\. /m, 'check one holds');
    like($ran->{out}, qr/^check two, the decoder: held\. /m, 'and check two');
    $ran = run('--zoom', '--seed', 'tulip', '--ratio', '5', '--out', 'none.mp4', @quick, @colours);
    is($ran->{exit}, 1, 'a ratio of 5: 1');
    like($ran->{err}, qr/\Akaleidoscope: ratio is 2, 4 or 8\n/, 'in the words of the module');
    $ran = run('--seed', 'tulip', '--realms', '3', '--out', 'none.mp4', @quick, @colours);
    like($ran->{err}, qr/\Akaleidoscope: realms is of a kaleidoscope that zooms in, and this is not one\n/, 'as are realms with no --zoom');
    ok(!-e path('none.mp4'), 'and no file');
    unlink map { path($_) } qw(zoom.mp4 module.mp4 checked.mp4);
}

# A still picture and a tile. With either, no video is written unless
# --out says where.
{
    require Image::Pixels;
    my $before = join ' ', left();
    my $k = Video::Kaleidoscope::kaleidoscope(colours => [ map { "#$_" } @colours ], seed => 'tulip', mirrors => 'rectangle', size => 64, seconds => 1);
    my $ran = run('--seed', 'tulip', '--mirrors', 'rectangle', '--still', 'one.png', '--frame', '7', @small, @colours);
    is($ran->{exit}, 0, 'with --still the program exits 0') or diag $ran->{err};
    like($ran->{out}, qr/\Aseed tulip: a rectangle chamber, .*\none\.png: 64 by 64, frame 7\n\z/, 'it says what the seed chose, and then the picture, its size and its frame');
    is(Image::Pixels::decode_file(path('one.png'))->{rgba}, $k->frame(7), 'the picture is that frame');
    is(join(' ', left()), join(' ', sort(split(' ', $before), 'one.png')), 'and no video is written: the picture is all that is new');
    $ran = run('--seed', 'tulip', '--mirrors', 'rectangle', '--tile', 'tile.png', '--still', 'first.bmp', '--out', 'with.mp4', @small, @colours);
    like($ran->{out}, qr/\nfirst\.bmp: 64 by 64, frame 0\ntile\.png: (\d+) by (\d+), frame 0\nwith\.mp4: 30 frames, \d+ bytes\n\z/, 'a still, a tile and --out together write all three, in that order');
    is(Image::Pixels::decode_file(path('first.bmp'))->{rgba}, $k->frame(0), 'the still is the first frame where none is said');
    ok(-s path('tile.png') && -s path('with.mp4'), 'and the tile and the video are there');
    $ran = run('--seed', 'tulip', '--mirrors', 'rosette 5', '--tile', 'none.png', @small, @colours);
    is($ran->{exit}, 1, 'a tile of a rosette: 1');
    like($ran->{err}, qr/\Akaleidoscope: tile: only a kaleidoscope of one flat seed, /, 'in the words of the module, after the program\'s name') or diag $ran->{err};
    $ran = run('--seed', 'tulip', '--still', 'x.txt', '--out', 'never.mp4', @small, @colours);
    is($ran->{exit}, 1, 'a still that ends as no picture does: 1');
    ok(!-e path('never.mp4'), 'and the video is not written after it');
    $ran = run('--seed', 'tulip', '--still', 'x.png', '--frame', '30', @small, @colours);
    like($ran->{err}, qr/still: there are 30 frames, numbered from 0\n/, 'and a frame past the last is refused');
    unlink map { path($_) } qw(one.png tile.png first.bmp with.mp4);
    is(join(' ', left()), $before, 'what was refused left nothing behind');
}

# --help and --version.
{
    my $ran = run('--help');
    is($ran->{exit}, 0, '--help exits 0');
    like($ran->{out}, qr/\Ausage: kaleidoscope /, 'and prints the usage on standard output');
    like($ran->{out}, qr/--\Q$_\E\b/, "which names --$_") for qw(seed out size rate seconds quality no-play check about solid mirrors depth threads still tile frame tube length shapes solids motion eye lens zoom ratio realms help version);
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
        [ 'mirrors with nothing after them', [ @colours, '--mirrors' ], qr/\Akaleidoscope: --mirrors needs a value\n/ ],
        [ 'a depth that is a word', [ '--solid', '--depth', 'deep', @colours ], qr/\Akaleidoscope: --depth takes a whole number\n/ ],
        [ 'threads that are a word', [ '--threads', 'all', @colours ], qr/\Akaleidoscope: --threads takes a whole number\n/ ],
        [ 'a length that is a word', [ '--tube', '--length', 'long', @colours ], qr/\Akaleidoscope: --length takes a whole number\n/ ],
        [ 'a ratio that is a word', [ '--zoom', '--ratio', 'double', @colours ], qr/\Akaleidoscope: --ratio takes a whole number\n/ ],
        [ 'realms with nothing after them', [ '--zoom', @colours, '--realms' ], qr/\Akaleidoscope: --realms needs a value\n/ ],
        [ 'zoom with a value', [ '--zoom=in', @colours ], qr/\Akaleidoscope: --zoom takes no value\n/ ],
        [ 'shapes that are a word', [ '--shapes', 'many', @colours ], qr/\Akaleidoscope: --shapes takes a whole number\n/ ],
        [ 'solids that are a fraction', [ '--solid', '--solids', '2.5', @colours ], qr/\Akaleidoscope: --solids takes a whole number\n/ ],
        [ 'motion under nought', [ '--motion', '-1', @colours ], qr/\Akaleidoscope: --motion takes a whole number\n/ ],
        [ 'a lens of nothing', [ '--solid', '--lens', '', @colours ], qr/\Akaleidoscope: --lens takes a whole number\n/ ],
        [ 'an eye with nothing after it', [ '--solid', @colours, '--eye' ], qr/\Akaleidoscope: --eye needs a value\n/ ],
        [ 'tube with a value', [ '--tube=yes', @colours ], qr/\Akaleidoscope: --tube takes no value\n/ ],
        [ 'a frame that is a word', [ '--still', 'x.png', '--frame', 'last', @colours ], qr/\Akaleidoscope: --frame takes a whole number\n/ ],
        [ 'a frame of no picture', [ '--frame', '3', @colours ], qr/\Akaleidoscope: --frame says which frame --still or --tile writes\n/ ],
        [ 'a still with nothing after it', [ @colours, '--still' ], qr/\Akaleidoscope: --still needs a value\n/ ],
        [ 'solid with a value', [ '--solid=yes', @colours ], qr/\Akaleidoscope: --solid takes no value\n/ ],
        [ '3d with a value', [ '--3d=1', @colours ], qr/\Akaleidoscope: --3d takes no value\n/ ],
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
