#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Cwd ();
use File::Spec ();
use File::Temp ();

# The player from Perl, at a pseudo-terminal, which `script` gives it:
# what it says of itself, frames shown, keys, the clock a test moves, a
# window that grows, and what is said when memory or the terminal fails.
#
# `script` takes its arguments in another order on Linux than here, so
# this is an author test and runs where `script` is the BSD one.

plan skip_all => 'the pseudo-terminal is made with the script of macOS or BSD' unless $^O eq 'darwin' || $^O =~ /bsd/;
my ($script) = grep { -x } map { File::Spec->catfile($_, 'script') } File::Spec->path;
plan skip_all => 'there is no script to make a pseudo-terminal with' unless $script;
plan skip_all => 'run from the dist\'s own directory' unless -f 'lib/Video/Frames.pm';

my $dir = File::Temp::tempdir(CLEANUP => 1);
my @inc = map { '-I' . (Cwd::abs_path($_) // $_) } grep { !ref } @INC;

# A program of Perl at the terminal. What is typed at it is typed after a
# wait, since what is typed before the terminal is made ready is thrown
# away when it is.
sub at_terminal {
    my ($code, %how) = @_;
    my $file = File::Spec->catfile($dir, 'at-terminal.pl');
    open my $out, '>', $file or die "cannot write $file: $!";
    print {$out} "use strict;\nuse warnings;\nuse Video::Frames qw(player);\n\$| = 1;\n",
        "my \$frame = join '', map { pack 'C4', \$_ * 3 % 256, \$_ * 5 % 256, \$_ * 7 % 256, 255 } 0 .. 32 * 32 - 1;\n", $code;
    close $out or die;
    pipe my $keys_read, my $keys_write or die "cannot make a pipe: $!";
    my $typist = fork;
    die "cannot fork: $!" unless defined $typist;
    if (!$typist) {
        close $keys_read;
        if (defined $how{keys}) {
            select undef, undef, undef, 1.5;
            syswrite $keys_write, $how{keys};
        }
        select undef, undef, undef, 30;
        exit 0;
    }
    close $keys_write;
    my $pid = fork;
    die "cannot fork: $!" unless defined $pid;
    if (!$pid) {
        chdir $dir or die;
        $ENV{VIDEO_FRAMES_TERMINAL} = $how{kind} // 'blocks';
        $ENV{TERM} = 'xterm-256color';
        delete @ENV{qw(TMUX KITTY_WINDOW_ID TERM_PROGRAM LC_TERMINAL ITERM_SESSION_ID COLORTERM NO_COLOR)};
        open STDIN, '<&', $keys_read or die "cannot take the keys: $!";
        open STDOUT, '>', 'said.txt' or die;
        open STDERR, '>&', \*STDOUT or die;
        exec { $script } $script, '-q', 'typescript', $^X, @inc, $file or die "cannot run $script: $!";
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

# A player: its kind, its size, frames by a clock the test moves, and its
# end.
{
    my ($exit, $typed) = at_terminal(<<'PERL');
Video::Frames::_clock_hook(1000);
my $p = player(rate => 30);
my @size = $p->size;
print "\nbegun: ", ref $p, ' ', $p->kind, " @size key ", $p->key, "\n";
my $went_on = 0;
my @due = ($p->next);
$went_on += $p->frame($frame, 32, 32) ? 1 : 0 for 1 .. 30;
push @due, $p->next;
Video::Frames::_clock_move(250);
$went_on += $p->frame($frame, 32, 32) ? 1 : 0;
push @due, $p->next, $p->next;
print "\ndue: @due\n";
my ($now, $waited, $waits) = Video::Frames::_clock_restore();
$p->end;
$p->end;
print "\nplayed: $went_on frames went on, the clock stands at $now after waiting $waited in $waits waits\n";
for my $method (qw(kind size next)) {
    print eval { $p->$method; 1 } ? "$method answered\n" : "refused: $@";
}
print eval { $p->frame($frame, 32, 32); 1 } ? "frame answered\n" : "refused: $@";
print 'the key after the end is ', $p->key, "\n";
my $again = player(rate => [ 30000, 1001 ], out => fileno STDOUT, in => fileno STDIN);
print "\na second player after the first has ended is a ", ref $again, "\n";
print eval { player(); 1 } ? "\na third began\n" : "\nrefused: $@";
undef $again;
my $more = player(out => fileno STDOUT);
print defined $more ? "\nand one more once that one is gone\n" : "\nno player\n";
undef $more;
PERL
    is($exit, 0, 'a program that plays frames at a terminal ends well');
    ok($typed =~ /^begun: Video::Frames::Player blocks 46 46 key 0\r?$/m, 'a player says its kind, its size and that no key has come')
        or diag join ' ', $typed =~ /^(begun: [^\r\n]*)/m;
    ok($typed =~ /^played: 31 frames went on, the clock stands at (\d+(?:\.\d+)?) after waiting (\d+(?:\.\d+)?) in (\d+) waits\r?$/m, '31 frames are shown and each says the playing goes on');
    my ($now, $waited, $waits) = ($1 // 0, $2 // 0, $3 // 0);
    cmp_ok(abs($waited - 29 * 1000 / 30), '<', 1, "by the test's clock the frames waited $waited thousandths of a second, which is 29 thirtieths of one");
    is($waits, 29, 'in 29 waits: the first frame and the one handed over late waited for nothing');
    my @drawn = $typed =~ /\e\[\?2026h/g;
    is(scalar @drawn, 31, 'and 31 frames were drawn');
    ok($typed =~ /^refused: kind: the player has been ended at /m, 'a player that has been ended says so of its kind');
    ok($typed =~ /^refused: size: the player has been ended at /m, 'of its size');
    ok($typed =~ /^refused: next: the player has been ended at /m, 'of the frame that is due');
    ok($typed =~ /^due: 0 30 36 36\r?$/m, 'the frame that is due: the first before any is shown, the next in order while the frames are in time, and the one whose time it is once they are late')
        or diag join ' ', $typed =~ /^(due: [^\r\n]*)/m;
    ok($typed =~ /^refused: frame: the player has been ended at /m, 'and of a frame');
    ok($typed =~ /^the key after the end is 0\r?$/m, 'and still says its last key');
    ok($typed =~ /^a second player after the first has ended is a Video::Frames::Player\r?$/m, 'a second player may begin once the first has ended');
    ok($typed =~ /^refused: player: one player plays at a time at /m, 'and a third may not while the second plays');
    ok($typed =~ /^and one more once that one is gone\r?$/m, 'but may once the second is let go of');
    my @taken = $typed =~ /\e\[\?1049h/g;
    my @given = $typed =~ /\e\[\?1049l/g;
    is(scalar @given, scalar @taken, 'every time the other screen was taken it was given back');
}

# Keys. q, Escape and Control-C say the playing is to stop, and any other
# key is given and the playing goes on.
for my $case ([ 'x', 120, 'goes on' ], [ 'q', 113, 'stops' ], [ "\e", 27, 'stops' ], [ "\x03", 3, 'stops' ]) {
    my ($key, $code, $what) = @$case;
    my ($exit, $typed) = at_terminal(<<'PERL', keys => $key);
my $p = player(rate => 20);
my ($went_on, $shown) = (1, 0);
while ($shown < 200 && !$p->key) {
    $went_on = $p->frame($frame, 32, 32) ? 1 : 0;
    $shown++;
}
my $key = $p->key;
$p->end;
print "\nthe key was $key and the playing ", ($went_on ? 'goes on' : 'stops'), " after $shown frames\n";
PERL
    ok($typed =~ /^the key was $code and the playing $what after \d+ frames\r?$/m, "a key of code $code is given, and the playing $what")
        or diag join ' ', $typed =~ /^(the key was [^\r\n]*)/m;
}

# Memory that runs out as a player begins, and when its window grows.
{
    my ($exit, $typed) = at_terminal(<<'PERL');
Video::Frames::_allocator_hook(-1);
{ my $counted = player() }
my $askings = Video::Frames::_allocator_calls();
for my $n (0 .. $askings - 1) {
    Video::Frames::_allocator_hook($n);
    print eval { player(); 1 } ? "\nasking $n: began\n" : "\nasking $n: refused: $@";
    print 'held after it: ', Video::Frames::_allocator_live(), "\n";
}
# A window that grows with memory to be had, counted and not counted down.
for my $after (-1, $askings + 1) {
    Video::Frames::_allocator_hook($after);
    my $grown = player(rate => 100);
    $grown->frame($frame, 32, 32) for 1 .. 3;
    system '/bin/stty', 'rows', '40', 'cols', '120';
    select undef, undef, undef, 0.2;
    $grown->frame($frame, 32, 32);
    my @grown = $grown->size;
    $grown->end;
    system '/bin/stty', 'rows', '24', 'cols', '80';
    select undef, undef, undef, 0.2;
    print "\nroom for a window of 120 by 40: @grown, in ", Video::Frames::_allocator_calls(), " askings\n";
}
Video::Frames::_allocator_hook($askings);
my $p = player(rate => 100);
$p->frame($frame, 32, 32) for 1 .. 3;
system '/bin/stty', 'rows', '60', 'cols', '200';
select undef, undef, undef, 0.2;
print eval { $p->frame($frame, 32, 32); 1 } ? "\ngrown: shown\n" : "\ngrown: refused: $@";
Video::Frames::_allocator_restore();
my @size = eval { $p->size };
print "\nthe size is now @size\n";
print eval { $p->frame($frame, 32, 32); 1 } ? "\nwith memory back: shown\n" : "\nwith memory back: refused: $@";
@size = $p->size;
print "\nand the size is @size\n";
$p->end;
PERL
    my @refused = $typed =~ /^asking \d+: refused: player: no memory[^\r\n]* at /mg;
    my @began = $typed =~ /^asking \d+: began/mg;
    cmp_ok(scalar @refused, '>=', 2, 'memory that runs out at each of the ' . scalar(@refused) . ' askings of a player beginning is said');
    is(scalar @began, 0, 'and none of them begins');
    is(scalar(() = $typed =~ /^held after it: 0\r?$/mg), scalar @refused, 'with nothing held after any');
    is(scalar(() = $typed =~ /^room for a window of 120 by 40: 78 78, in \d+ askings\r?$/mg), 2, 'a window that grows with memory to be had is shown at its new size')
        or diag join ' | ', $typed =~ /^(room for [^\r\n]*)/mg;
    ok($typed =~ /^grown: refused: frame: no memory[^\r\n]* at /m, 'a window that grows with no memory for its larger frame: the frame says so')
        or diag join ' ', $typed =~ /^(grown: [^\r\n]*)/m;
    ok($typed =~ /^with memory back: shown\r?$/m, 'and with memory back the next frame is shown');
    ok($typed =~ /^and the size is 118 118\r?$/m, 'at the size of the larger window') or diag join ' ', $typed =~ /^(and the size is [^\r\n]*)/m;
}

done_testing;
