#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Cwd ();
use File::Spec ();
use File::Temp ();

# The program at a pseudo-terminal, which `script` gives it. It plays,
# writes its file and exits 0, and what it writes to the terminal begins
# by taking the other screen and ends by giving it back. Sent Control-C
# while it writes, it leaves no file and exits 130.
#
# `script` takes its arguments in another order on Linux than here, so
# this is an author test and runs where `script` is the BSD one.

plan skip_all => 'the pseudo-terminal is made with the script of macOS or BSD' unless $^O eq 'darwin' || $^O =~ /bsd/;
my ($script) = grep { -x } map { File::Spec->catfile($_, 'script') } File::Spec->path;
plan skip_all => 'there is no script to make a pseudo-terminal with' unless $script;
my $program = File::Spec->rel2abs(File::Spec->catfile('bin', 'kaleidoscope'));
plan skip_all => 'run from the dist\'s own directory' unless -f $program;

my $dir = File::Temp::tempdir(CLEANUP => 1);
my @inc = map { '-I' . (Cwd::abs_path($_) // $_) } grep { !ref } @INC;
my @colours = qw(ff0044 ffd400 0b3d91);

# The program under script, with what is typed at it typed after a wait:
# what is typed before the terminal is made ready is thrown away when it
# is, as it is for a person.
sub at_terminal {
    my ($kind, $typed_keys, @arguments) = @_;
    pipe my $keys_read, my $keys_write or die "cannot make a pipe: $!";
    my $typist = fork;
    die "cannot fork: $!" unless defined $typist;
    if (!$typist) {
        close $keys_read;
        if (defined $typed_keys) {
            select undef, undef, undef, 1.5;
            syswrite $keys_write, $typed_keys;
        }
        # Held open until the program is done, so that script does not
        # tell it the typing has ended.
        select undef, undef, undef, 30;
        exit 0;
    }
    close $keys_write;
    my $pid = fork;
    die "cannot fork: $!" unless defined $pid;
    if (!$pid) {
        chdir $dir or die;
        $ENV{VIDEO_FRAMES_TERMINAL} = $kind;
        $ENV{TERM} = 'xterm-256color';
        delete @ENV{qw(TMUX KITTY_WINDOW_ID TERM_PROGRAM LC_TERMINAL ITERM_SESSION_ID COLORTERM NO_COLOR)};
        open STDIN, '<&', $keys_read or die "cannot take the keys: $!";
        open STDOUT, '>', 'said.txt' or die;
        open STDERR, '>&', \*STDOUT or die;
        # A list in place of the program's arguments is a command of its own.
        my @command = ref $arguments[0] ? @{ $arguments[0] } : ($^X, @inc, $program, @arguments);
        exec { $script } $script, '-q', 'typescript', @command or die "cannot run $script: $!";
    }
    close $keys_read;
    waitpid $pid, 0;
    my $exit = $? >> 8;
    kill 'TERM', $typist;
    waitpid $typist, 0;
    open my $in, '<:raw', File::Spec->catfile($dir, 'typescript') or return ($exit, '');
    local $/;
    my $typed = <$in>;
    close $in;
    return ($exit, $typed);
}

my @short = ('--size', '64', '--rate', '5', '--seconds', '1');
my @long  = ('--size', '64', '--rate', '2', '--seconds', '6');

# Nothing typed: the loop plays once to its end, and the file is written.
{
    my ($exit, $typed) = at_terminal('blocks', undef, '--seed', 'tulip', '--out', 'played.mp4', @short, @colours);
    is($exit, 0, 'at a terminal the program exits 0');
    ok(-s File::Spec->catfile($dir, 'played.mp4'), 'and writes its file');
    ok($typed =~ /seed tulip: /, 'it says what the seed chose');
    ok($typed =~ /\e\[\?1049h/, 'takes the other screen to play on');
    ok($typed =~ /\e\[\?1049l/, 'and gives it back');
    cmp_ok(rindex($typed, "\e[?1049l"), '<', index($typed, 'played.mp4: '), 'before it says the path and its size');
    my @blocks = $typed =~ /\x{e2}\x{96}\x{80}/g;
    cmp_ok(scalar @blocks, '>', 100, 'what it played is half blocks, ' . scalar(@blocks) . ' of them');
    ok($typed =~ /played\.mp4: 5 frames, \d+ bytes/, 'and the last line is the path and its size');
    ok($typed =~ /\e\[\?25h/, 'and the cursor is shown again');
}

# A solid kaleidoscope is played rough first, and then written.
{
    my ($exit, $typed) = at_terminal('blocks', undef, '--solid', '--mirrors', 'box', '--seed', 'tulip', '--out', 'solid.mp4', @short, @colours);
    is($exit, 0, 'with --solid at a terminal the program exits 0');
    ok($typed =~ /seed tulip: a room of mirrors, the box, /, 'it says the room the seed is in');
    ok($typed =~ /\e\[\?1049h/ && $typed =~ /\e\[\?1049l/, 'takes the other screen to play on, and gives it back');
    my @blocks = $typed =~ /\x{e2}\x{96}\x{80}/g;
    cmp_ok(scalar @blocks, '>', 100, 'what it played is half blocks, ' . scalar(@blocks) . ' of them');
    cmp_ok(rindex($typed, "\e[?1049l"), '<', index($typed, 'solid.mp4: '), 'and then writes its file and says the path');
    ok($typed =~ /solid\.mp4: 5 frames, \d+ bytes/ && -s File::Spec->catfile($dir, 'solid.mp4'), 'which is there');
}
{
    my ($exit, $typed) = at_terminal('blocks', 'q', '--solid', '--mirrors', 'rosette 6', '--seed', 'tulip', '--out', 'left.mp4', @long, @colours);
    is($exit, 0, 'q typed while a solid one plays: the program exits 0');
    ok(!-e File::Spec->catfile($dir, 'left.mp4'), 'with no file written');
}

# With --no-play nothing is played, and the terminal is sent no picture.
{
    my ($exit, $typed) = at_terminal('blocks', undef, '--no-play', '--seed', 'tulip', '--out', 'quiet.mp4', @short, @colours);
    is($exit, 0, 'with --no-play it exits 0');
    ok($typed !~ /\e\[\?1049h/, 'and never takes the other screen');
    ok(-s File::Spec->catfile($dir, 'quiet.mp4'), 'and writes its file');
    ok($typed =~ /writing frame 5 of 5/, 'with a line of progress, since standard error is the terminal');
}

# A key that is not q typed while it plays: the playing ends, and the
# file is written.
{
    my ($exit, $typed) = at_terminal('blocks', ' ', '--seed', 'tulip', '--out', 'skipped.mp4', @long, @colours);
    is($exit, 0, 'a space typed while it plays: the program exits 0');
    ok(-s File::Spec->catfile($dir, 'skipped.mp4'), 'and the file is written');
    ok($typed =~ /\e\[\?1049l/, 'with the screen given back first');
}

# q typed while it plays: no file, and 0.
{
    my ($exit, $typed) = at_terminal('blocks', 'q', '--seed', 'tulip', '--out', 'stopped.mp4', @long, @colours);
    is($exit, 0, 'q typed while it plays: the program exits 0');
    ok(!-e File::Spec->catfile($dir, 'stopped.mp4'), 'with no file written');
    ok($typed =~ /stopped, and no file was written/, 'and says so');
    ok($typed =~ /\e\[\?1049l/, 'with the screen given back');
}

# Control-C typed while it plays: no file, and 130.
{
    my ($exit, $typed) = at_terminal('blocks', "\x03", '--seed', 'tulip', '--out', 'interrupted.mp4', @long, @colours);
    is($exit, 130, 'Control-C typed while it plays: the program exits 130');
    ok(!-e File::Spec->catfile($dir, 'interrupted.mp4'), 'with no file written');
    ok($typed =~ /\e\[\?1049l/, 'and the screen given back');
}

# Control-C typed while it writes, with nothing played: no file is left,
# nor the one beside it, and 130.
{
    my ($exit, $typed) = at_terminal('blocks', "\x03", '--no-play', '--seed', 'tulip', '--out', 'long.mp4', '--size', '720', '--seconds', '60', @colours);
    is($exit, 130, 'Control-C typed while it writes: the program exits 130');
    opendir my $d, $dir or die;
    my @left = grep { /^long\.mp4/ } readdir $d;
    closedir $d;
    is_deeply(\@left, [], 'and neither the file nor the one beside it is left');
    ok($typed =~ /stopped, and no file was written/, 'and it says so');
}

# A program of Perl at the terminal, for what the module's own play does
# there. rows and cols make the terminal that small first.
sub perl_at_terminal {
    my ($code, %how) = @_;
    my $file = File::Spec->catfile($dir, 'at-terminal.pl');
    open my $out, '>', $file or die "cannot write $file: $!";
    print {$out} "use strict;\nuse warnings;\nuse Video::Frames ();\nuse Video::Kaleidoscope qw(kaleidoscope);\nuse Video::Kaleidoscope::CLI ();\n\$| = 1;\n",
        "my \@colours = qw(ff0044 ffd400 0b3d91);\n", $code;
    close $out or die;
    my @command = ($^X, @inc, $file);
    @command = ('/bin/sh', '-c', "stty rows $how{rows} cols $how{cols}; exec \"\$@\"", 'sh', @command) if $how{rows};
    return at_terminal('blocks', $how{keys}, \@command);
}

# play, twice round, with nothing typed: it gives 0.
{
    my ($exit, $typed) = perl_at_terminal(<<'PERL');
my $k = kaleidoscope(colours => \@colours, seed => 'tulip', size => 64, rate => 5, seconds => 1);
my $key = $k->play(loops => 2);
print "\nthe key was ", defined $key ? $key : 'undef', "\n";
PERL
    is($exit, 0, 'play at a terminal ends well');
    ok($typed =~ /the key was 0\b/, 'and gives 0 where the loops played to their end');
    my @drawn = $typed =~ /\e\[\?2026h/g;
    cmp_ok(scalar @drawn, '>=', 10, 'two loops of five frames are ten frames drawn, or more with the first') or diag scalar @drawn;
    ok($typed =~ /\e\[\?1049l/, 'and the screen is given back');
}

# A key ends it, and is given.
{
    my ($exit, $typed) = perl_at_terminal(<<'PERL', keys => 'x');
my $k = kaleidoscope(colours => \@colours, seed => 'tulip', size => 64, rate => 2, seconds => 6);
my $key = $k->play(loops => 3);
print "\nthe key was ", defined $key ? $key : 'undef', "\n";
PERL
    ok($typed =~ /the key was 120\b/, 'a key typed while play plays ends it, and play gives the key');
}

# A solid kaleidoscope at a terminal of a hundred rows: it is drawn rough,
# at no more than 128 a side, and shown as large as the terminal is.
{
    my ($exit, $typed) = perl_at_terminal(<<'PERL', rows => 100, cols => 300);
my $k = kaleidoscope(colours => \@colours, seed => 'tulip', solid => 1, mirrors => 'tetrahedron 1', rate => 5, seconds => 1);
my $key = $k->play;
print "\nthe key was ", defined $key ? $key : 'undef', "\n";
PERL
    is($exit, 0, 'a solid kaleidoscope played at a large terminal ends well');
    ok($typed =~ /the key was 0\b/, 'and gives 0 where the loop played to its end');
    my @drawn = $typed =~ /\e\[\?2026h/g;
    cmp_ok(scalar @drawn, '>=', 3, scalar(@drawn) . ' frames of it were drawn in the second it plays for');
}

# A terminal of four rows: the loop is drawn at the least size and shown
# as small as that.
{
    my ($exit, $typed) = perl_at_terminal(<<'PERL', rows => 4, cols => 20);
my $k = kaleidoscope(colours => \@colours, seed => 'tulip', size => 64, rate => 5, seconds => 1);
my $key = $k->play;
print "\nthe key was ", defined $key ? $key : 'undef', "\n";
PERL
    is($exit, 0, 'play in a terminal of four rows ends well');
    ok($typed =~ /the key was 0\b/, 'having played');
}

# What cannot be had while playing is said, and the terminal is left as it
# was each time.
{
    my ($exit, $typed) = perl_at_terminal(<<'PERL');
my $k = kaleidoscope(colours => \@colours, seed => 'tulip', size => 64, rate => 5, seconds => 1);
sub tried {
    my ($what) = @_;
    my $key = eval { $k->play };
    my $why = $@;
    Video::Frames::_allocator_restore();
    Video::Kaleidoscope::_allocator_restore();
    Video::Kaleidoscope::_sine_bits(60);
    print "\n$what: ", defined $key ? "played, and the key was $key" : "refused: $why", "\n";
    return defined $key;
}
# Memory in Video::Frames failing at each asking in turn, until it plays.
for my $n (0 .. 60) {
    Video::Frames::_allocator_hook($n);
    last if tried("frames $n");
}
# This module's own memory: the frame it draws into, then the fold at the
# terminal's size. Each time of a kaleidoscope that has not played, since
# one that has played keeps its fold at that size.
for my $n (0, 1) {
    $k = kaleidoscope(colours => \@colours, seed => 'tulip', size => 64, rate => 5, seconds => 1);
    Video::Kaleidoscope::_allocator_hook($n);
    tried("own $n");
}
# Mirrors that cannot be drawn at the terminal's size, nor at eight sizes
# under it.
my $seven = Video::Kaleidoscope::_kaleidoscope(colours => \@colours, seed => 'tulip', size => 16, rate => 5, seconds => 1, mirrors => [ 0, 7, 3, 0, 0, 0, 0, 0, 0 ]);
$k = $seven;
Video::Kaleidoscope::_sine_bits(8);
tried('fold');
tried('after');
PERL
    is($exit, 0, 'a program that is refused memory while it plays ends well');
    my @frames = $typed =~ /^frames (\d+): refused: play: the frames could not be shown at /mg;
    my ($played) = $typed =~ /^frames (\d+): played, and the key was 0/m;
    cmp_ok(scalar @frames, '>=', 2, 'with memory in Video::Frames failing at each of its first ' . scalar(@frames) . ' askings, play says the frames could not be shown');
    is($played, scalar @frames, 'and at the next it plays');
    is(scalar(() = $typed =~ /^own [01]: refused: play: the frames could not be shown at /mg), 2, 'and it says so where this module\'s own memory fails, for the frame and for the fold');
    ok($typed =~ /^fold: refused: play: the frames could not be shown at /m, 'and where the mirrors cannot be drawn at the terminal\'s size or near it');
    ok($typed =~ /^after: played, and the key was 0/m, 'and after all of it the loop plays');
    my @taken = $typed =~ /\e\[\?1049h/g;
    my @given = $typed =~ /\e\[\?1049l/g;
    is(scalar @given, scalar @taken, 'every time the other screen was taken it was given back');
}

# A window that grows while the loop plays, with no memory for the larger
# picture: the frames could not be shown, and the terminal is given back.
{
    my ($exit, $typed) = perl_at_terminal(<<'PERL');
my $k = kaleidoscope(colours => \@colours, seed => 'tulip', size => 64, rate => 2, seconds => 8);
Video::Frames::_allocator_hook(-1);
$k->play(loops => 1) if 0;
my $short = kaleidoscope(colours => \@colours, seed => 'tulip', size => 64, rate => 5, seconds => 1);
$short->play;
my $askings = Video::Frames::_allocator_calls();
Video::Frames::_allocator_hook($askings);
my $sizer = fork;
die "cannot fork: $!" unless defined $sizer;
if (!$sizer) {
    select undef, undef, undef, 1.5;
    system '/bin/stty', 'rows', '60', 'cols', '200';
    exit 0;
}
my $key = eval { $k->play };
my $why = $@;
Video::Frames::_allocator_restore();
waitpid $sizer, 0;
print "\nafter $askings askings: ", defined $key ? "played, and the key was $key" : "refused: $why", "\n";
PERL
    ok($typed =~ /^after \d+ askings: refused: play: the frames could not be shown at /m, 'a window that grows with no memory for it: the frames could not be shown')
        or diag join ' ', $typed =~ /^(after [^\n]*)/m;
    my @taken = $typed =~ /\e\[\?1049h/g;
    my @given = $typed =~ /\e\[\?1049l/g;
    is(scalar @given, scalar @taken, 'and the screen is given back');
}

# The program, where the loop cannot be played for want of memory: it says
# so and writes the file all the same.
{
    my ($exit, $typed) = perl_at_terminal(<<'PERL');
Video::Kaleidoscope::_allocator_hook(-1);
{ my $counted = kaleidoscope(colours => \@colours, seed => 'tulip', size => 64, rate => 5, seconds => 1) }
my $askings = Video::Kaleidoscope::_allocator_calls();
Video::Kaleidoscope::_allocator_hook($askings);
my $code = Video::Kaleidoscope::CLI::run('--seed', 'tulip', '--out', 'unplayed.mp4', '--size', '64', '--rate', '5', '--seconds', '1', @colours);
Video::Kaleidoscope::_allocator_restore();
print "\nthe program answered $code\n";
PERL
    ok($typed =~ /kaleidoscope: the loop could not be played here, and is written all the same/, 'the program says where the loop could not be played');
    ok($typed =~ /the program answered 0\b/, 'and answers 0');
    ok(-s File::Spec->catfile($dir, 'unplayed.mp4'), 'with the file written');
}

# The signal itself, sent to the program while it plays: no file, and 130.
{
    my ($exit, $typed) = perl_at_terminal(<<'PERL');
my $sender = fork;
die "cannot fork: $!" unless defined $sender;
if (!$sender) {
    select undef, undef, undef, 1.5;
    kill 'INT', getppid;
    exit 0;
}
my $code = Video::Kaleidoscope::CLI::run('--seed', 'tulip', '--out', 'signalled.mp4', '--size', '64', '--rate', '2', '--seconds', '8', @colours);
waitpid $sender, 0;
print "\nthe program answered $code\n";
PERL
    ok($typed =~ /the program answered 130\b/, 'sent the signal while it plays, the program answers 130');
    ok(!-e File::Spec->catfile($dir, 'signalled.mp4'), 'with no file written');
    ok($typed =~ /\e\[\?1049l/, 'and the screen given back');
}

done_testing;
