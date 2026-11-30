#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Cwd ();
use File::Spec ();
use File::Temp ();
use Picture::Lock;
use Picture::Lock::Picker ();

# The picker at a terminal. t/72-picker.t runs it against a terminal that is
# not there. Here the piclock command is started at a real one, made for it
# by tools/picker-drive.py, and a mouse and keys are played at it: the
# terminal is found though standard input is something else, it is put into
# the state the picker needs and put back, a signal and a change of size
# arrive as they do from a terminal, and what is locked by presses opens
# with the pixels those presses were worked out to be.

my $driver = 'tools/picker-drive.py';
plan skip_all => "$driver is not here" unless -f $driver;
plan skip_all => 'there is no picker on this system' unless Picture::Lock::Picker::_here();
plan skip_all => 'JSON::PP is not here' unless eval { require JSON::PP; 1 };
my ($python) = grep { -x } map { "$_/python3" } split /:/, $ENV{PATH} // '';
plan skip_all => 'python3 is not here, and it is what makes the terminal' unless $python;

my $picture = Cwd::abs_path('t/data/pixels/jpeg-444.jpg');
my ($W, $H) = (61, 43);
my $piclock = Cwd::abs_path('bin/piclock');
my @perl    = ($^X, map { '-I' . File::Spec->rel2abs($_) } grep { !ref && -d } @INC);
my $dir     = File::Temp::tempdir(CLEANUP => 1);
my @cost    = ('--memory', 8, '--passes', 1);
my $json    = JSON::PP->new->ascii;

my ($TAKEN, $LEFT) = ("\e[?1049h", "\e[?1049l");

# The terminal says nothing of itself but what each run sets.
delete @ENV{qw(TMUX TERM_PROGRAM LC_TERMINAL ITERM_SESSION_ID KITTY_WINDOW_ID NO_COLOR COLORTERM
    PICLOCK_PICTURES LC_ALL LC_CTYPE PICKER_DRIVE_CELL)};
$ENV{TERM} = 'xterm-256color';
$ENV{LANG} = 'en_US.UTF-8';

# The kinds of terminal that are played: what each leaves in the environment,
# how large it says a cell is, and how wide the reach of a click is drawn.
my %kind = (
    characters => { env => { COLORTERM => 'truecolor' }, reach => 16 },
    plain      => { env => { NO_COLOR => 1, LANG => 'C' }, reach => 16 },
    iterm      => { env => { TERM_PROGRAM => 'iTerm.app', PICKER_DRIVE_CELL => '17.50;8.00;2.0' }, cell => [ 16, 35 ], reach => 8 },
    kitty      => { env => { PICLOCK_PICTURES => 'kitty' }, reach => 8 },
    mute       => { env => { TERM_PROGRAM => 'iTerm.app' }, reach => 8 },
    sized      => { env => { PICLOCK_PICTURES => 'kitty', PICKER_DRIVE_PIXELS => '1280x816' }, cell => [ 16, 34 ], reach => 8 },
    deaf       => { env => { COLORTERM => 'truecolor', PICKER_DRIVE_DEAF => 1 }, reach => 16 },
    zoomed     => { env => { COLORTERM => 'truecolor' }, reach => 32 },
    inside     => { env => { TERM_PROGRAM => 'iTerm.app', TMUX => '/tmp/tmux-0/default,1,0' }, reach => 16 },
    crowded    => { env => { COLORTERM => 'truecolor', PICKER_DRIVE_CROWD => 1100 }, reach => 16 },
);

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

# The two presses that make a click on one pixel of the picture, in a
# terminal of one kind and size: the cell of the whole picture that shows
# the pixel, and the cell of the nearer view that press brings which shows
# it. And the click those presses are, by the rules of a press.
sub presses {
    my ($kind, $cols, $rows, $radius, $x, $y) = @_;
    my @whole = ($W, $H, 1, $cols, $rows - 1, @{ $kind{$kind}{cell} // [] });
    my ($c1, $r1) = Picture::Lock::Picker::_cell($x, $y, @whole) or die "pixel $x,$y is not in the whole view";
    my ($wide, $high, $left, $top, undef, undef, $x0, $y0, $nx, $dx, $ny, $dy) = Picture::Lock::Picker::_view(@whole);
    my $u = $x0 + int((2 * ($c1 - $left) + 1) * $nx / (2 * $dx));
    my $v = $y0 + int((2 * ($r1 - $top) + 1) * $ny / $dy);
    $u = $wide - 1 if $u > $wide - 1;
    $v = $high - 1 if $v > $high - 1;
    my @near = ($W, $H, 1, $cols, $rows - 1, $u, $v, $radius, $kind{$kind}{reach});
    my ($c2, $r2) = Picture::Lock::Picker::_cell($x, $y, @near) or die "pixel $x,$y is not in the nearer view";
    my @click = Picture::Lock::Picker::_press($c2, $r2, @near);
    return ([ $c1, $r1 ], [ $c2, $r2 ], \@click);
}

sub mouse { my ($cell) = @_; return sprintf "\e[<0;%d;%dM", $cell->[0] + 1, $cell->[1] + 1 }

# The steps that click each of these pixels with the mouse.
sub clicked {
    my ($kind, $cols, $rows, $radius, @pixels) = @_;
    return map { my ($first, $second) = presses($kind, $cols, $rows, $radius, @$_); (mouse($first), mouse($second)) } @pixels;
}

# One run of a program at a terminal: what kind and size, the steps, and
# the program with its words. How it ended, whether the terminal was left
# as it was found, and everything that was written to it.
my $runs = 0;
sub ran {
    my ($kind, $cols, $rows, $steps, @program) = @_;
    my $stem = "$dir/run" . ++$runs;
    open my $out, '>', "$stem.json" or die "cannot write $stem.json: $!";
    print {$out} $json->encode($steps);
    close $out or die "cannot write $stem.json: $!";
    local @ENV{ keys %{ $kind{$kind}{env} } } = values %{ $kind{$kind}{env} };
    open my $said, '-|', $python, $driver, $cols, $rows, "$stem.json", "$stem.out", @program
        or die "cannot run $python: $!";
    my $line = do { local $/; <$said> } // '';
    close $said;
    my $told = eval { $json->decode($line) } // { ended => "nothing was said: $line", restored => 0 };
    return ($told->{ended}, $told->{restored} ? 1 : 0, slurp("$stem.out"), $told);
}

# The same for the piclock command, given its words.
sub played { my ($kind, $cols, $rows, $steps, @words) = @_; return ran($kind, $cols, $rows, $steps, @perl, $piclock, @words) }

sub count_of { my ($in, $what) = @_; my $n = () = $in =~ /\Q$what\E/g; return $n }

# ---- something to lock ----------------------------------------------------- #

my $source = "$dir/Accounts";
mkdir $source or die "cannot make $source: $!";
for my $file ([ 'ledger.txt', "what is owed\n" x 40 ], [ 'empty', '' ]) {
    open my $out, '>:raw', "$source/$file->[0]" or die $!;
    print {$out} $file->[1];
    close $out or die $!;
}

my @pixels = ([ 10, 8 ], [ 48, 6 ], [ 14, 34 ], [ 50, 30 ]);
my @others = ([ 30, 20 ], [ 5, 40 ], [ 55, 3 ], [ 20, 12 ]);

# ---- locked by presses, opened by numbers ---------------------------------- #

# With a radius of nothing only the very pixel opens the file, so a file
# locked by presses that opens with the pixels worked out for them was
# clicked on exactly those pixels.
{
    my $locked = "$dir/exact.plock";
    my @once   = clicked('characters', 80, 24, 0, @pixels);
    my ($ended, $restored, $wrote) = played('characters', 80, 24, [ @once, "\r", @once ],
        'lock', $source, '--to', $locked, '--image', $picture, '--pick', '--radius', 0, @cost);
    is($ended, 'exit 0', 'a directory is locked by presses of the mouse, made twice');
    ok($restored, 'and the terminal is left set as it was found');
    is(count_of($wrote, $TAKEN) . ' ' . count_of($wrote, $LEFT), '1 1', 'taken over once and given back once');
    ok(index($wrote, $TAKEN) < index($wrote, $LEFT), 'in that order');
    ok($wrote !~ /\e\]1337;File=|\e_G/, 'a terminal that shows no pictures is sent none');
    ok($wrote !~ /\[<0;\d+;\d+M/, 'and nothing that was pressed is shown back by the terminal');
    like($wrote, qr/\xE2\x96[\x80\x8C\x96\x98\x9B\x9D\x9E]/, 'it is drawn in blocks, for it reads UTF-8');

    my @clicks = map { (presses('characters', 80, 24, 0, @$_))[2] } @pixels;
    is_deeply(\@clicks, \@pixels, 'each pair of presses is worked out to be the pixel it was aimed at');
    my $read = eval { Picture::Lock->verify(from => $locked, image => $picture, clicks => \@clicks) };
    ok($read, 'the file opens with those pixels as numbers, and no pixel beside them would do') or diag $@;
    my $beside = [ map { [ @$_ ] } @clicks ];
    $beside->[2][0]++;
    ok(!eval { Picture::Lock->verify(from => $locked, image => $picture, clicks => $beside); 1 }, 'one pixel off is not it');
}

# ---- the same clicks at other terminals ------------------------------------ #

my $locked = "$dir/Accounts.plock";
{
    my @once = clicked('characters', 80, 24, 1, @pixels);
    my ($ended) = played('characters', 80, 24, [ @once, "\r", @once ],
        'lock', $source, '--to', $locked, '--image', $picture, '--pick', '--radius', 1, @cost);
    is($ended, 'exit 0', 'locked again, with a radius of one pixel');
}

{
    # A terminal that says it is iTerm2, larger, and that answers how large a cell is.
    my ($ended, $restored, $wrote) = played('iterm', 100, 30, [ clicked('iterm', 100, 30, 1, @pixels) ],
        'unlock', $locked, '--to', "$dir/out-iterm", '--image', $picture, '--pick');
    is($ended, 'exit 0', 'it is unlocked by presses at a terminal of another size that is sent pictures');
    ok($restored, 'which is left as it was found');
    like($wrote, qr/\e\]1337;ReportCellSize\e\\/, 'the terminal was asked how large a cell is');
    like($wrote, qr/\e\]1337;File=inline=1;size=\d+;width=\d+;height=\d+;preserveAspectRatio=0:iVBOR/, 'and was sent the picture as a picture');
    is(slurp("$dir/out-iterm/ledger.txt"), slurp("$source/ledger.txt"), 'what comes out is what went in');
}

{
    my ($ended, $restored, $wrote) = played('kitty', 80, 24, [ clicked('kitty', 80, 24, 1, @pixels) ],
        'verify', $locked, '--image', $picture, '--pick');
    is($ended, 'exit 0', 'it is read whole after presses at a terminal that takes pictures the other way');
    like($wrote, qr/\e_Ga=T,f=24,s=\d+,v=\d+,c=\d+,r=\d+,z=-1,C=1,q=2,m=[01];/, 'which was sent them that way');
    my $forgot = rindex $wrote, "\e_Ga=d,d=A,q=2\e\\";
    ok($forgot >= 0 && $forgot < index($wrote, $LEFT), 'and was told to forget them before it was given back');
    ok($restored, 'left as it was found');
}

{
    # One that says it is iTerm2 and does not answer when it is asked how
    # large a cell is. The asking waits a fifth of a second and no longer.
    my ($ended, $restored, $wrote) = played('mute', 80, 24, [ clicked('mute', 80, 24, 1, @pixels) ],
        'verify', $locked, '--image', $picture, '--pick');
    is($ended, 'exit 0', 'a terminal that is asked how large a cell is and says nothing is not waited on');
    like($wrote, qr/\e\]1337;File=inline=1;/, 'and is sent pictures all the same');
    ok($restored, 'left as it was found');
}

{
    my ($ended, $restored, $wrote) = played('plain', 80, 24, [ clicked('plain', 80, 24, 1, @pixels) ],
        'verify', $locked, '--image', $picture, '--pick');
    is($ended, 'exit 0', 'and after presses at a terminal with no colours and no blocks');
    ok($wrote !~ /\e\[[34]8;|\xE2\x96/, 'which was sent neither');
}

{
    # Marks, and a nearer view twice as near, asked for on the command line.
    my ($ended, $restored, $wrote) = played('zoomed', 80, 24, [ clicked('zoomed', 80, 24, 1, @pixels) ],
        'verify', $locked, '--image', $picture, '--pick', '--marks', '--zoom', 2);
    is($ended, 'exit 0', '--zoom 2 looks twice as near, and presses worked out for that open the file');
    like($wrote, qr/\e\[38;2;255;255;255;48;2;200;0;0mx/, 'and --marks draws a mark where a click fell');
}

# ---- the function ---------------------------------------------------------- #

{
    # pick itself, from a program of one line: the clicks it gives back, and undef when it is left.
    # No radius is given, so it is the one the engine chooses for a picture of this size.
    my $radius  = Picture::Lock::_clicks_default_radius($W, $H);
    is($radius, 1, 'the engine would choose a radius of one pixel for this picture');
    my $program = 'my $got = pick(image => $ARGV[0], count => 4); open my $out, ">", $ARGV[1] or die $!; '
                . 'print {$out} defined $got ? join(" ", map { "$_->[0],$_->[1]" } @$got) : "undef"; close $out or die $!;';
    my @pick = (@perl, '-MPicture::Lock::Picker=pick', '-e', $program, $picture);
    my ($ended, $restored) = ran('characters', 80, 24, [ clicked('characters', 80, 24, 1, @pixels) ], @pick, "$dir/picked");
    is($ended, 'exit 0', 'pick is called from a program at a terminal');
    is(slurp("$dir/picked"), join(' ', map { "$_->[0],$_->[1]" } @pixels), 'and gives back the pixels that were pressed, in order');
    ok($restored, 'with the terminal left as it was found');
    ($ended, $restored) = ran('characters', 80, 24, [ clicked('characters', 80, 24, 1, $pixels[0]), 'q' ], @pick, "$dir/left");
    is($ended . ' ' . slurp("$dir/left"), 'exit 0 undef', 'left with q, it gives back undef and the program goes on');
    ok($restored, 'with the terminal left as it was found');
}

# ---- the keys alone -------------------------------------------------------- #

{
    # The pointer is not there until a key first moves it, and then it is in
    # the middle. It stays where it was put when the view changes.
    my ($cols, $rows) = (80, 24);
    my @at = (int($cols / 2), int(($rows - 1) / 2));
    my @steps = ('l');
    for my $pixel (@pixels) {
        for my $cell ((presses('characters', $cols, $rows, 1, @$pixel))[0, 1]) {
            my ($dx, $dy) = ($cell->[0] - $at[0], $cell->[1] - $at[1]);
            my $keys = ($dx > 0 ? 'l' x $dx : 'h' x -$dx) . ($dy > 0 ? 'j' x $dy : 'k' x -$dy);
            push @steps, grep { length } $keys;
            push @steps, ' ';
            @at = @$cell;
        }
    }
    my ($ended, $restored) = played('characters', $cols, $rows, \@steps, 'verify', $locked, '--image', $picture, '--pick');
    is($ended, 'exit 0', 'the keys alone make the same clicks: a pointer moved a cell at a time, and the space bar');
    ok($restored, 'and the terminal is left as it was found');
}

{
    # An escape alone goes back from the nearer view with nothing recorded.
    # It is one byte, and so is the head of what the mouse sends next: only
    # the wait after it says which it was.
    my ($first) = presses('characters', 80, 24, 1, @{ $others[0] });
    my @steps = (mouse($first), "\e", clicked('characters', 80, 24, 1, @pixels));
    my ($ended) = played('characters', 80, 24, \@steps, 'verify', $locked, '--image', $picture, '--pick');
    is($ended, 'exit 0', 'an escape sent alone goes back, and the press before it was no click');
}

# ---- what a terminal does of itself ---------------------------------------- #

{
    # It is made larger between the second click and the third.
    my @steps = (clicked('characters', 80, 24, 1, @pixels[0, 1]), [ 120, 40 ], clicked('characters', 120, 40, 1, @pixels[2, 3]));
    my ($ended, $restored, $wrote) = played('characters', 80, 24, \@steps, 'verify', $locked, '--image', $picture, '--pick');
    is($ended, 'exit 0', 'the terminal changes size between two clicks, and the clicks are still the same pixels');
    ok($restored, 'and it is left as it was found');
}

{
    my ($ended, $restored, $wrote) = played('characters', 80, 24, [ clicked('characters', 80, 24, 1, @others) ],
        'verify', $locked, '--image', $picture, '--pick');
    is($ended, 'exit 1', 'presses on other places do not open it, and the command ends as it does for any wrong clicks');
    ok($restored, 'with the terminal as it was found');
}

{
    my ($first) = presses('characters', 80, 24, 1, @{ $pixels[0] });
    my ($ended, $restored, $wrote) = played('characters', 80, 24, [ mouse($first), 'q' ], 'verify', $locked, '--image', $picture, '--pick');
    is($ended, 'exit 3', 'the picker is left with q, and the command says it was refused');
    ok($restored, 'with the terminal as it was found');
    is(count_of($wrote, $TAKEN) . ' ' . count_of($wrote, $LEFT), '1 1', 'taken over once and given back once');
    like($wrote, qr/the picker was closed before the clicks were made/, 'and it says why');
}

{
    # The key that sends a signal still sends it: the terminal is given back
    # first, and then the signal does what it was sent to do.
    my ($ended, $restored, $wrote) = played('iterm', 100, 30, [ clicked('iterm', 100, 30, 1, $pixels[0]), "\x03" ],
        'unlock', $locked, '--to', "$dir/never", '--image', $picture, '--pick');
    is($ended, 'signal 2', 'control and c ends the command by the signal it sends');
    ok($restored, 'with the terminal as it was found');
    ok(index($wrote, $LEFT) > index($wrote, $TAKEN), 'given back before it died');
    ok(!-e "$dir/never", 'and nothing was unlocked');
}

{
    # The key that stops a command. The terminal is given back before the
    # command stops, for it is the shell that has it next, and when the
    # command is carried on the asking is over.
    my ($ended, $restored, $wrote, $told) = played('characters', 80, 24, [ clicked('characters', 80, 24, 1, $pixels[0]), "\x1a" ],
        'verify', $locked, '--image', $picture, '--pick');
    is($told->{stopped}, 1, 'control and z stops the command');
    ok($told->{calm_when_stopped}, 'with the terminal as it was found while it is stopped');
    is($ended, 'exit 3', 'and carried on, it finds the asking over and says it was refused');
    is(count_of($wrote, $TAKEN) . ' ' . count_of($wrote, $LEFT), '1 1', 'the terminal taken over once and given back once');
}

{
    # A terminal that says how many pixels its window is: a cell is that
    # many of them, and a picture too large for the cells is laid over them
    # by the shape of a cell. The picture is made here, for none that ships
    # is that large.
    my ($w, $h) = (400, 300);
    my $rows = join '', map { my $y = $_; join '', map { pack 'C3', $_ & 255, $y & 255, ($_ + $y) & 255 } 0 .. $w - 1 } 0 .. $h - 1;
    my $large = "$dir/large.bmp";
    open my $out, '>:raw', $large or die "cannot write $large: $!";
    print {$out} 'BM', pack('V x4 V', 54 + length $rows, 54), pack('V l< l< v v V V l< l< V V', 40, $w, $h, 1, 24, 0, length $rows, 2835, 2835, 0, 0), $rows;
    close $out or die "cannot write $large: $!";
    my @told   = Picture::Lock::Picker::_view($w, $h, 1, 80, 23, 16, 34);
    my @untold = Picture::Lock::Picker::_view($w, $h, 1, 80, 23);
    isnt($told[4], $untold[4], 'a cell of 16 by 34 pixels lays that picture over other cells than a cell of unknown size does');
    my ($ended, $restored, $wrote) = played('sized', 80, 24, [ 'q' ], 'verify', $locked, '--image', $large, '--pick');
    is($ended, 'exit 3', 'the picker is shown that picture at a terminal that says how many pixels its window is, and is left');
    my ($across, $down) = $wrote =~ /\e_Ga=T,f=24,s=\d+,v=\d+,c=(\d+),r=(\d+),/;
    is(join(' ', $across // 'none', $down // 'none'), join(' ', $told[4], int(($told[5] + 1) / 2)),
        'and the picture is laid over the cells by the size the terminal gave');

    # The same picture at a terminal that answers how large a cell is: the
    # answer is in points and a scale, and is read as 16 by 35 pixels.
    @told   = Picture::Lock::Picker::_view($w, $h, 1, 100, 29, 16, 35);
    @untold = Picture::Lock::Picker::_view($w, $h, 1, 100, 29);
    isnt($told[4], $untold[4], 'on 100 columns too, a cell of 16 by 35 lays it over other cells than one of unknown size');
    ($ended, $restored, $wrote) = played('iterm', 100, 30, [ 'q' ], 'verify', $locked, '--image', $large, '--pick');
    ($across, $down) = $wrote =~ /\e\]1337;File=inline=1;size=\d+;width=(\d+);height=(\d+);/;
    is(join(' ', $across // 'none', $down // 'none'), join(' ', $told[4], int(($told[5] + 1) / 2)),
        'and a terminal that answers 17.50 by 8.00 points at a scale of 2 is taken at that');
}

{
    # A terminal that says it is iTerm2, with tmux in between: pictures do
    # not pass through, so it is not asked and is sent none. It names no
    # number of colours, so it is given the 256.
    my ($ended, $restored, $wrote) = played('inside', 80, 24, [ 'q' ], 'verify', $locked, '--image', $picture, '--pick');
    is($ended, 'exit 3', 'the picker is shown with tmux in between, and left');
    ok($wrote !~ /\e\]1337;/, 'it is not asked how large a cell is, and is sent no picture');
    ok($wrote =~ /\e\[[34]8;5;\d+m/ && $wrote !~ /\e\[[34]8;2;/, 'and the picture is drawn in the 256 colours');
}

SKIP: {
    # A program with more than a thousand files open: the terminal it then
    # opens has a number past what a wait can be asked about, and the picker
    # says it has no terminal where it would otherwise write past its own
    # memory.
    my ($ended, $restored, $wrote) = played('crowded', 80, 24, [ 'q' ], 'verify', $locked, '--image', $picture, '--pick');
    skip 'this system will not let a program have 1100 files open', 3 if $ended eq 'exit 126';
    is($ended, 'exit 4', 'with 1100 files open already the picker does not ask');
    like($wrote, qr/there is no terminal to show the picture at/, 'and says there is no terminal it can use');
    is(count_of($wrote, $TAKEN), 0, 'and the terminal was never taken over');
}

{
    # A command that takes no notice of that signal, as one put in the
    # background does, is not ended by it. The picker is left all the same.
    my ($ended, $restored, $wrote) = played('deaf', 80, 24, [ clicked('deaf', 80, 24, 1, $pixels[0]), "\x03" ],
        'verify', $locked, '--image', $picture, '--pick');
    is($ended, 'exit 3', 'where the signal is one the command takes no notice of, the picker is left and the command says so');
    ok($restored, 'with the terminal as it was found');
    is(count_of($wrote, $TAKEN) . ' ' . count_of($wrote, $LEFT), '1 1', 'taken over once and given back once');
}

# ---- several pictures -------------------------------------------------------- #

# The same picture twice is two pictures of a list. New clicks are asked for
# on each in turn, and then on each again.
{
    my $set  = "$dir/set.plock";
    my @one  = @pixels[ 0, 1 ];
    my @two  = @pixels[ 2, 3 ];
    my @on_1 = clicked('characters', 80, 24, 1, @one);
    my @on_2 = clicked('characters', 80, 24, 1, @two);
    my ($ended, $restored, $wrote) = played('characters', 80, 24, [ @on_1, "\r", 0.3, @on_2, "\r", 0.3, @on_1, 0.3, @on_2 ],
        'lock', $source, '--to', $set, '--image', $picture, '--image', $picture, '--pick', @cost);
    is($ended, 'exit 0', 'a directory is locked with two pictures, each clicked on in turn and then each again');
    ok($restored, 'and the terminal is left set as it was found');
    is(count_of($wrote, $TAKEN) . ' ' . count_of($wrote, $LEFT), '4 4', 'it was taken over and given back four times, once for each asking');
    ok($wrote =~ qr/picture 1 of 2, click 1: press to look closer\.  enter: done\.  q: leave/, 'the first asking says which picture, and that enter ends it');
    ok($wrote =~ qr/picture 2 of 2, click 2: press to look closer\.  enter: done\.  q: leave/, 'for the second picture too');
    ok($wrote =~ qr/picture 1 of 2, again, click 1 of 2: press to look closer\.  q: leave/, 'the second asking says again, and how many');
    ok(index($wrote, 'picture 2 of 2, click 1') < index($wrote, 'picture 1 of 2, again'), 'and comes after the whole of the first');
    my @clicks = map { [ map { (presses('characters', 80, 24, 1, @$_))[2] } @$_ ] } \@one, \@two;
    my @list   = map { { image => $picture, clicks => $_ } } @clicks;
    ok(eval { Picture::Lock->verify(from => $set, pictures => \@list) }, 'the file opens with those pixels as numbers, picture by picture') or diag $@;
    ok(!eval { Picture::Lock->verify(from => $set, pictures => [ reverse @list ]); 1 }, 'and not with the clicks of the one on the other');

    # At a terminal, a file that takes two pictures asks for each.
    ($ended, $restored, $wrote) = played('iterm', 100, 30, [ clicked('iterm', 100, 30, 1, @one), 0.3, clicked('iterm', 100, 30, 1, @two) ],
        'verify', $set, '--image', $picture, '--image', $picture, '--pick');
    is($ended, 'exit 0', 'it is read whole after presses on each of its two pictures');
    ok($wrote =~ qr/picture 2 of 2, click 1 of 2: press to look closer\.  q: leave/, 'the words say which picture and how many clicks it takes');
    ok($restored, 'left as it was found');

    # The second asking does not match the first: the whole is begun again.
    my $again = "$dir/again.plock";
    my @off   = clicked('characters', 80, 24, 1, $pixels[2], [ 30, 20 ]);
    ($ended, $restored, $wrote) = played('characters', 80, 24,
        [ @on_1, "\r", 0.3, @on_2, "\r", 0.3, @on_1, 0.3, @off, 0.3, @on_1, "\r", 0.3, @on_2, "\r", 0.3, @on_1, 0.3, @on_2 ],
        'lock', $source, '--to', $again, '--image', $picture, '--image', $picture, '--pick', @cost);
    is($ended, 'exit 0', 'a second asking that does not match the first begins the whole again, and it is then locked');
    is(count_of($wrote, $TAKEN), 8, 'after eight askings');
    ok($wrote =~ qr/those were not the same clicks, so begin again\.  picture 1 of 2, click 1: press\e/, 'and the words say why, at the first picture');
    ok(eval { Picture::Lock->verify(from => $again, pictures => \@list) }, 'it opens with the clicks that were made the same twice') or diag $@;
}

# ---- pictures that are inside the file ------------------------------------------ #

{
    my $baked = "$dir/baked.plock";
    my @clicks = map { [ map { (presses('characters', 80, 24, 1, @$_))[2] } @$_ ] } \@pixels, \@others;
    Picture::Lock->lock(directory => $source, to => $baked, pictures => [ map { { image => $picture, clicks => $_ } } @clicks ],
        bake => 1, memory => 8192, passes => 1);
    my ($ended, $restored, $wrote) = played('iterm', 100, 30, [ clicked('iterm', 100, 30, 1, @pixels), 0.3, clicked('iterm', 100, 30, 1, @others) ],
        'unlock', $baked, '--to', "$dir/out-baked", '--pick');
    is($ended, 'exit 0', 'a file with its pictures inside is unlocked at a terminal with no picture named: it shows its own');
    ok($restored, 'and the terminal is left as it was found');
    is(count_of($wrote, $TAKEN), 2, 'once for each picture');
    is(count_of($wrote, "\e]1337;File=inline=1;") >= 2 ? 'sent' : 'not sent', 'sent', 'each is sent to the terminal as a picture, from the bytes that were in the file');
    ok($wrote =~ qr/picture 2 of 2, click 1 of 4: press to look closer\.  q: leave/, 'and the words say which picture, and how many clicks the file says it takes');
    is(slurp("$dir/out-baked/ledger.txt"), slurp("$source/ledger.txt"), 'what comes out is what went in');

    ($ended, $restored, $wrote) = played('characters', 80, 24, [ clicked('characters', 80, 24, 1, @pixels), 0.3, 'q' ], 'verify', $baked, '--pick');
    is($ended, 'exit 3', 'left at its second picture, nothing is opened');
    ok($restored, 'and the terminal is as it was found');
}

done_testing;
