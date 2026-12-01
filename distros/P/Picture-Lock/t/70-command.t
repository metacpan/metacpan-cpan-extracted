#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Config;
use Cwd ();
use Errno ();
use File::Spec;
use File::Temp ();
use FindBin ();
use POSIX ();
use Picture::Lock;
use Picture::Lock::Picker ();
use Picture::Lock::CLI;

# The piclock command, run as a program: every verb, clicks on the command
# line and on standard input, each status it ends with, and what it says.
# What it locks the module unlocks, and the other way.

my $piclock = File::Spec->catfile(Cwd::abs_path($FindBin::Bin), File::Spec->updir, 'bin', 'piclock');
my @perl    = ($^X, map { '-I' . File::Spec->rel2abs($_) } grep { !ref && -d } @INC);
my $dir     = File::Temp::tempdir(CLEANUP => 1);
my $null    = File::Spec->devnull;

# What may be done with a file or a directory made here is what these tests
# say of it, whatever whoever runs them has set for their own.
umask 022;

$ENV{LC_ALL} = 'C';
# What the system says of a thing that is not there. The words are the
# system's own and are not the same on every one, so they are asked for, in
# the plain locale the command is run in.
POSIX::setlocale(POSIX::LC_ALL(), 'C');
my $NOT_THERE = do { local $! = Errno::ENOENT(); "$!" };

sub written {
    my ($path, $bytes) = @_;
    open my $out, '>:raw', $path or die "cannot write $path: $!";
    print {$out} $bytes;
    close $out or die "cannot write $path: $!";
    return $path;
}

sub slurped {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    return scalar <$in>;
}

# One run. Standard input is the text given, or nothing. A value in fds is
# put where the command can read it as a descriptor, and its number is put in
# the place of the word FD among the arguments. The three streams of this
# process are turned to files for as long as the command runs, and put back:
# it is run with no shell, its streams are its parent's, and that is a way
# of starting it that every perl from 5.10 has.
my $runs = 0;
sub piclock {
    my ($given, @args) = @_;
    $given = { stdin => $given } unless ref $given;
    my $stem = "$dir/run" . ++$runs;
    my $in_path = defined $given->{stdin} ? written("$stem.in", $given->{stdin}) : $null;
    my $handed;
    if (defined $given->{fd}) {
        written("$stem.fd", $given->{fd});
        local $^F = 255;
        open $handed, '<', "$stem.fd" or die "cannot read $stem.fd: $!";
        @args = map { $_ eq 'FD' ? fileno($handed) : $_ } @args;
    }
    # With no terminal behind it: a command that goes looking for one must
    # find none, and not wait at the terminal the tests were started from.
    my @apart = $given->{apart} ? ($^X, '-MPOSIX', '-e', 'POSIX::setsid(); exec @ARGV or die "cannot run: $!"') : ();
    my @command = (@apart, @perl, $piclock, @args);
    open my $in_was, '<&', \*STDIN or die "cannot keep standard input: $!";
    open my $out_was, '>&', \*STDOUT or die "cannot keep standard output: $!";
    open my $err_was, '>&', \*STDERR or die "cannot keep standard error: $!";
    open STDIN, '<', $in_path or die "cannot read $in_path: $!";
    open STDOUT, '>', "$stem.out" or die "cannot write $stem.out: $!";
    open STDERR, '>', "$stem.err" or die "cannot write $stem.err: $!";
    system { $command[0] } @command;
    my $wait = $?;
    open STDIN, '<&', $in_was or die "cannot give standard input back: $!";
    open STDOUT, '>&', $out_was or die "cannot give standard output back: $!";
    open STDERR, '>&', $err_was or die "cannot give standard error back: $!";
    close $_ for grep { defined } $in_was, $out_was, $err_was, $handed;
    my $status = $wait & 127 ? "signal $wait" : $wait >> 8;
    return ($status, slurped("$stem.out"), slurped("$stem.err"));
}

# The same in one string, for a test that holds all three.
sub ran { my ($status, $out, $err) = piclock(@_); return "$status|$out|$err" }

sub status { return (piclock(@_))[0] }

sub said {
    my ($code) = @_;
    return 'no croak' if eval { $code->(); 1 };
    (my $why = $@) =~ s/ at \S+ line \d+\.\n\z//;
    return $why;
}

sub swapped { my ($text, $from, $to) = @_; $text =~ s/\Q$from\E/$to/g; return $text }

# ---- what needs no file ------------------------------------------------------

is(ran(undef, '--help'), '0|' . Picture::Lock::CLI->usage . '|', '--help prints what the module has for it, and that is all');
is(ran(undef, '-h'), ran(undef, 'help'), '-h and help print it too');
is(ran(undef, '--version'), "0|piclock $Picture::Lock::VERSION\n|", '--version is the module\'s');

my $png   = "\x89PNG\r\n\x1a\n" . pack('N a4 N N', 13, 'IHDR', 1920, 1080) . 'and the rest';
my $other = "\x89PNG\r\n\x1a\n" . pack('N a4 N N', 13, 'IHDR', 1920, 1080) . 'and another rest';
written("$dir/harbour.png", $png);
written("$dir/quay.png", $other);
written("$dir/notes.txt", 'not a picture');
my $image  = "$dir/harbour.png";
my @clicks = ([ 412, 96 ], [ 1310, 540 ], [ 88, 901 ], [ 960, 333 ], [ 1702, 77 ]);
my $colons = join ':', map { "$_->[0],$_->[1]" } @clicks;
my $lines  = join '', map { "$_->[0],$_->[1]\n" } @clicks;
my @cost   = ('--memory', 8, '--passes', 1);
my @with   = ('--image', $image, '--clicks', $colons);
my $more   = 'piclock --help says more';

my @usage = (
    [ 'nothing at all', "say what to do: lock, unlock, verify, list, rekey, pictures, info or calibrate. $more" ],
    [ 'a verb there is not', "there is no 'frob': it is lock, unlock, verify, list, rekey, pictures, info or calibrate. $more", 'frob', 'x' ],
    [ 'an option there is not', "unknown option: --frob. $more", 'lock', 'x', '--frob' ],
    [ 'an option of another verb', "unknown option: --remove. $more", 'unlock', 'x.plock', '--remove', @with ],
    [ 'an option with one dash', "unknown option: -x. $more", 'info', '-x' ],
    [ 'an option with nothing after it', '--image needs something after it', 'lock', 'x', '--image' ],
    [ 'something joined to an option that stands alone', '--pick takes nothing after it', 'lock', 'x', '--image', $image, '--pick=1' ],
    [ 'no name', "info takes a name. $more", 'info' ],
    [ 'an empty name', "info takes a name. $more", 'info', '' ],
    [ 'two names', "info takes one name, and was given more. $more", 'info', 'a', 'b' ],
    [ 'no picture', 'lock needs --image', 'lock', 'x' ],
    [ 'clicks given and asked for', '--clicks gives the clicks and --pick asks for them: it is one or the other', 'lock', 'x', @with, '--pick' ],
    [ 'a zoom of 3', '--zoom is 2, 4 or 8', 'lock', 'x', @with, '--zoom', 3 ],
    [ 'memory of 7', '--memory is a whole number from 8 to 4096, in MiB', 'lock', 'x', @with, '--memory', 7 ],
    [ 'memory of 4097', '--memory is a whole number from 8 to 4096, in MiB', 'lock', 'x', @with, '--memory', 4097 ],
    [ 'memory that is a word', '--memory is a whole number from 8 to 4096, in MiB', 'lock', 'x', @with, '--memory', 'lots' ],
    [ 'memory with a zero before it', '--memory is a whole number from 8 to 4096, in MiB', 'lock', 'x', @with, '--memory', '08' ],
    [ 'no passes', '--passes is a whole number from 1 to 64', 'lock', 'x', @with, '--passes', 0 ],
    [ '65 passes', '--passes is a whole number from 1 to 64', 'lock', 'x', @with, '--passes', 65 ],
    [ 'a radius that is a fraction', '--radius is a whole number from 0 to 29524', 'lock', 'x', @with, '--radius', '13.5' ],
    [ 'a directory with no name of its own', '. has no name to put .plock after: say which file with --to', 'lock', '.', @with ],
    [ 'the directory above', '../.. has no name to put .plock after: say which file with --to', 'lock', '../..', @with ],
    [ 'a file that does not end in .plock', 'x.locked does not end in .plock: say which directory with --to', 'unlock', 'x.locked', @with ],
    [ 'a file that is only .plock', 'a/.plock has no name before its .plock: say which directory with --to', 'unlock', 'a/.plock', @with ],
    [ 'a passphrase both ways', '--passphrase and a descriptor are two ways to give one passphrase', 'lock', 'x', @with, '--passphrase', '--passphrase-fd', 3 ],
    [ 'a descriptor that is a word', '--passphrase-fd is the number of a descriptor that is open', 'lock', 'x', @with, '--passphrase-fd', 'three' ],
    [ 'a passphrase taken off and put on', '--no-passphrase takes the passphrase off, and cannot go with a new one', 'rekey', 'x', @with, '--no-passphrase', '--new-passphrase' ],
);
for my $case (@usage) {
    my ($what, $says, @args) = @$case;
    is(ran(undef, @args), "4||piclock: $says\n", "usage: $what");
}

my $form = 'clicks are x,y pairs with a colon between them, as 412,96:1310,540:88,901:960,333';
for my $case ([ 'with spaces', '412,96 1310,540 88,901 960,333' ], [ 'with a zero before a number', '0412,96:1310,540:88,901:960,333' ],
              [ 'with a colon after them', "$colons:" ], [ 'that are empty', '' ], [ 'that are words', 'here:there' ],
              [ 'with a number of nine digits', '123456789,1:1,1:2,2:3,3' ], [ 'with a minus sign', '412,-96:1310,540:88,901:960,333' ],
              [ 'with a number missing', '412,:1310,540:88,901:960,333' ], [ 'with two colons together', '412,96::1310,540:88,901' ]) {
    is(ran(undef, 'lock', "$dir/x", '--image', $image, @cost, '--clicks', $case->[1]), "4||piclock: $form\n", "usage: clicks $case->[0]");
}

# ---- lock, and what there is to see of a locked file ---------------------------

unless (Picture::Lock::_container_supported() && $^O ne 'MSWin32') {
    diag($^O eq 'MSWin32' ? 'the rest is written for the disk of a POSIX system: t/57-windows.t is what Windows runs' : 'nothing is locked on this system, so no more of the command is run');
    done_testing;
    exit;
}

my $tree = "$dir/Accounts";
mkdir $_ or die "cannot make $_: $!" for $tree, "$tree/sub", "$tree/empty";
written("$tree/ledger.txt", "ledger\n");
written("$tree/sub/more.txt", 'more');
symlink 'ledger.txt', "$tree/link" or die "cannot link: $!";
chmod 0640, "$tree/sub/more.txt";
utime 1_700_000_000, 1_700_000_000, "$tree/ledger.txt";

my $keep = "piclock: keep $image exactly as it is. The same picture saved again, resized or stripped of its metadata will never open";
my $long;
{
    my ($status, $out, $err) = piclock(undef, 'lock', $tree, @with, @cost);
    ($long) = $out =~ /\A\Q$tree.plock\E: locked\. 6 entries, 11 bytes, (\d+) bytes long\n\z/;
    ok($status == 0 && $long, 'lock DIR with clicks on the command line makes DIR.plock and says what it holds') or diag "$status|$out|$err";
    is($err, "$keep $tree.plock\n", 'and says to keep the picture as it is');
    is(-s "$tree.plock", $long, 'the file is as long as it said');
}
ok(-f "$tree.plock" && !-e "$tree.plock.partial", 'the file is there and nothing is left beside it');
is(ran($lines, 'lock', "$tree/", '--to', "$dir/second.plock", '--image', $image, @cost),
    "0|$dir/second.plock: locked. 6 entries, 11 bytes, $long bytes long\n|$keep $dir/second.plock\n",
    'lock with clicks on standard input and --to makes the file named, and a slash after DIR is not part of its name');
is(ran(swapped($lines, "\n", "\r\n"), 'verify', "$tree.plock", '--image', $image), "0|$tree.plock: sound. 6 entries, 11 bytes\n|",
    'verify with clicks on standard input, their lines ended as another system ends them');
is(ran(undef, 'verify', "$dir/second.plock", @with), "0|$dir/second.plock: sound. 6 entries, 11 bytes\n|", 'the two files open with the same clicks');

my $info = Picture::Lock->info("$tree.plock");
is(ran(undef, 'info', "$tree.plock"),
    '0|' . join('', map { sprintf "%-10s %s\n", $_->[0], $_->[1] }
        [ version => 1 ], [ holds => 'a directory' ], [ memory => 8192 ], [ passes => 1 ], [ lanes => 1 ],
        [ pictures => 1 ], [ inside => 'no' ], [ radius => 13 ], [ clicks => 5 ],
        [ passphrase => 'no' ], [ affordable => 'yes' ], [ length => $long ], [ chunks => 1 ]) . '|',
    'info says what the file says to anyone');
is_deeply([ @{$info}{qw(memory passes radius clicks length chunks)} ], [ 8192, 1, 13, 5, $long, 1 ], 'which is what the module reads from it');

{
    my ($status, $out, $err) = piclock(undef, 'list', "$tree.plock", @with);
    my $entries = Picture::Lock->list(from => "$tree.plock", image => $image, clicks => \@clicks);
    my @want = map {
        my @at = gmtime $_->{mtime};
        sprintf '%s %04o %s %04d-%02d-%02dT%02d:%02d:%02dZ %s%s', substr($_->{type}, 0, 1), $_->{mode}, $_->{size},
            $at[5] + 1900, $at[4] + 1, @at[ 3, 2, 1, 0 ], (length $_->{path} ? $_->{path} : '.'),
            ($_->{type} eq 'link' ? " -> $_->{target}" : '');
    } @$entries;
    is_deeply([ $status, $err, [ split /\n/, $out ] ], [ 0, '', \@want ], 'list prints an entry a line, as the module lists them');
    like($out, qr/^f 0644 7 2023-11-14T22:13:20Z ledger\.txt$/m, 'a file: its kind, its mode, its size, when it was modified, its path');
    like($out, qr/^l \d{4} \d+ \S+ link -> ledger\.txt$/m, 'a link has what it points at after it');
    like($out, qr/\Ad 0755 0 \S+ \.\n/, 'and the directory itself is a dot');
}

# ---- unlock, and the command and the module each way -----------------------------

sub tree_of {
    my ($root) = @_;
    my (%seen, @todo);
    @todo = ('');
    while (defined(my $at = shift @todo)) {
        my $path = length $at ? "$root/$at" : $root;
        my @stat = lstat $path or die "cannot stat $path: $!";
        if (-l _) {
            $seen{$at} = 'link ' . readlink $path;
        } elsif (-d _) {
            $seen{$at} = sprintf 'directory %04o', $stat[2] & 07777;
            opendir my $in, $path or die "cannot read $path: $!";
            push @todo, map { length $at ? "$at/$_" : $_ } grep { $_ ne '.' && $_ ne '..' } readdir $in;
        } else {
            $seen{$at} = sprintf 'file %04o %d %s', $stat[2] & 07777, $stat[9], slurped($path);
        }
    }
    return \%seen;
}

is(ran(undef, 'unlock', "$tree.plock", '--to', "$dir/Back", @with), "0|$dir/Back: 6 entries, 11 bytes\n|", 'unlock with --to makes the directory named');
is_deeply(tree_of("$dir/Back"), tree_of($tree), 'and it holds what was locked: every file, link, mode and time');
rename "$dir/second.plock", "$dir/Second.plock" or die "cannot rename: $!";
is(ran($lines, 'unlock', "$dir/Second.plock", '--image', $image), "0|$dir/Second: 6 entries, 11 bytes\n|", 'unlock FILE.plock with no --to makes FILE');
is_deeply(tree_of("$dir/Second"), tree_of($tree), 'which holds the same');

{
    local ($Picture::Lock::MEMORY, $Picture::Lock::PASSES) = (8192, 1);
    is_deeply(tree_of(do { Picture::Lock->unlock(from => "$tree.plock", to => "$dir/ByModule", image => $image, clicks => \@clicks); "$dir/ByModule" }),
        tree_of($tree), 'what the command locked the module unlocks');
    Picture::Lock->lock(directory => $tree, to => "$dir/module.plock", image => $image, clicks => \@clicks);
    is(ran(undef, 'unlock', "$dir/module.plock", '--to', "$dir/ByCommand", @with), "0|$dir/ByCommand: 6 entries, 11 bytes\n|", 'and what the module locked the command unlocks');
    is_deeply(tree_of("$dir/ByCommand"), tree_of($tree), 'to the same directory');
    is(slurped("$tree.plock") eq slurped("$dir/module.plock") ? 'the same bytes' : 'other bytes', 'other bytes',
        'the two files are not the same bytes, each having drawn its own, and each opens with the same picture and clicks');
}

# ---- every status it ends with ----------------------------------------------------

my $locked = "$tree.plock";
my $sealed = slurped($locked);
my @wrong = (
    [ 'one click out of place', 'cannot unlock', '--image', $image, '--clicks', swapped($colons, '1702,77', '1702,177') ],
    [ 'the clicks in another order', 'cannot unlock', '--image', $image, '--clicks', join ':', reverse split /:/, $colons ],
    [ 'another picture of the same size', 'cannot unlock', '--image', "$dir/quay.png", '--clicks', $colons ],
    [ 'four clicks where it takes five', 'not the number of clicks this takes', '--image', $image, '--clicks', swapped($colons, ':1702,77', '') ],
    [ 'a passphrase where none is expected', "$locked expects no passphrase", @with, '--passphrase-fd', 'FD' ],
);
for my $case (@wrong) {
    my ($what, $says, @args) = @$case;
    is(ran({ fd => "a phrase\n" }, 'verify', $locked, @args), "1||piclock: $says\n", "status 1, what was offered does not open it: $what");
}
is(said(sub { Picture::Lock->verify(from => $locked, image => $image, clicks => [ reverse @clicks ]) }), 'cannot unlock', 'the module says the same of it');
is(ran(undef, 'unlock', $locked, '--to', "$dir/Never", '--image', $image, '--clicks', join ':', reverse split /:/, $colons), "1||piclock: cannot unlock\n",
    'an unlock that does not open says so');
ok(!-e "$dir/Never" && !-e "$dir/Never.partial", 'and makes nothing');

written("$dir/flipped.plock", substr($sealed, 0, 400) . chr(ord(substr $sealed, 400, 1) ^ 1) . substr($sealed, 401));
written("$dir/short.plock", substr($sealed, 0, 500));
written("$dir/header.plock", substr($sealed, 0, 100) . chr(ord(substr $sealed, 100, 1) ^ 1) . substr($sealed, 101));
my @damaged = (
    [ 'a byte of its contents changed', 'damaged at chunk 0', 'verify', "$dir/flipped.plock", @with ],
    [ 'its end cut off', 'damaged at chunk 0', 'verify', "$dir/short.plock", @with ],
    [ 'a byte of its header changed', "$dir/header.plock: damaged data", 'verify', "$dir/header.plock", @with ],
    [ 'a picture given as a locked file', "$image: not made by Picture::Lock", 'verify', $image, @with ],
    [ 'info of a file that is not one', "$dir/notes.txt: not made by Picture::Lock", 'info', "$dir/notes.txt" ],
    [ 'info of a file with a damaged header', "$dir/header.plock: damaged data", 'info', "$dir/header.plock" ],
    [ 'a list of a damaged file', 'damaged at chunk 0', 'list', "$dir/flipped.plock", @with ],
    [ 'an unlock of a damaged file', 'damaged at chunk 0', 'unlock', "$dir/flipped.plock", '--to', "$dir/Never", @with ],
);
for my $case (@damaged) {
    my ($what, $says, @args) = @$case;
    is(ran(undef, @args), "2||piclock: $says\n", "status 2, damaged or not a locked file: $what");
}
ok(!-e "$dir/Never" && !-e "$dir/Never.partial", 'and an unlock of a damaged file leaves nothing');
is(said(sub { Picture::Lock->verify(from => "$dir/flipped.plock", image => $image, clicks => \@clicks) }), 'damaged at chunk 0', 'the module says the same of it');

mkdir "$dir/Taken" or die "cannot make $dir/Taken: $!";
written("$dir/half.plock.partial", 'left by a run that did not finish');
mkdir "$dir/Odd" or die "cannot make $dir/Odd: $!";
written("$dir/Odd/fine", 'fine');
my $pipe = eval { require POSIX; POSIX::mkfifo("$dir/Odd/a pipe", 0600) };
my @refused = (
    [ 'the file is there already', "$locked is there already", 'lock', $tree, @with, @cost ],
    [ 'a run that did not finish left its file', "$dir/half.plock.partial is there: a run that did not finish left it. Look at it, and remove it",
        'lock', $tree, '--to', "$dir/half.plock", @with, @cost ],
    [ 'the directory is there already', "$dir/Taken is there already", 'unlock', $locked, '--to', "$dir/Taken", @with ],
    [ 'three clicks', 'a picture takes 4 to 16 clicks', 'lock', $tree, '--to', "$dir/n.plock", '--image', $image, @cost, '--clicks', '412,96:1310,540:88,901' ],
    [ 'seventeen clicks', 'a picture takes 4 to 16 clicks', 'lock', $tree, '--to', "$dir/n.plock", '--image', $image, @cost, '--clicks', join ':', ('7,7') x 17 ],
    [ 'a click off the picture', 'a click is outside the image', 'lock', $tree, '--to', "$dir/n.plock", '--image', $image, @cost, '--clicks', swapped($colons, '412,96', '1920,96') ],
    [ 'every click in one place', 'at least three clicks must be in different places', 'lock', $tree, '--to', "$dir/n.plock", '--image', $image, @cost, '--clicks', join ':', ('412,96') x 5 ],
    [ 'a picture that is not there', "cannot read $dir/none.png: $NOT_THERE", 'lock', $tree, '--to', "$dir/n.plock", '--image', "$dir/none.png", @cost, '--clicks', $colons ],
    [ 'a picture with no size', "the size of $dir/notes.txt could not be read: it is not a PNG, a JPEG, a GIF, a BMP or a WebP",
        'lock', $tree, '--to', "$dir/n.plock", '--image', "$dir/notes.txt", @cost, '--clicks', $colons ],
    ($pipe ? [ 'a directory with a pipe in it', 'the directory holds what cannot be kept: pipe a pipe', 'lock', "$dir/Odd", @with, @cost ] : ()),
);
for my $case (@refused) {
    my ($what, $says, @args) = @$case;
    is(ran(undef, @args), "3||piclock: $says\n", "status 3, refused with nothing made: $what");
}
ok(!-e "$dir/n.plock" && !-e "$dir/n.plock.partial" && !-e "$dir/Odd.plock", 'and nothing was made by any of them');
is(said(sub { Picture::Lock->unlock(from => $locked, to => "$dir/Taken", image => $image, clicks => \@clicks) }), "$dir/Taken is there already", 'the module says the same of a name that is taken');

is(ran(undef, 'lock', $tree, '--to', "$dir/n.plock", @with, @cost, '--radius', 19),
    "4||piclock: the radius is one of 0, 1, 4, 13, 40, 121, 364, 1093, 3280, 9841 and 29524, and sixteen cells of it must fit along the longer side of the image\n",
    'status 4: a radius a locked file cannot have');
my @stdin = (
    [ 'none', '', 'no clicks came from standard input. ' . $more ],
    [ 'a second line that is not a click', "412,96\nhere\n88,901\n960,333\n", 'line 2 from standard input is not a click: a click is x,y' ],
    [ 'two clicks on a line', "412,96 1310,540\n88,901\n960,333\n", 'line 1 from standard input is not a click: a click is x,y' ],
    [ 'two empty lines together', "412,96\n\n\n88,901\n960,333\n", 'line 3 from standard input ends a picture that has no clicks' ],
    [ 'an empty line before any click', "\n412,96\n88,901\n960,333\n", 'line 1 from standard input ends a picture that has no clicks' ],
    [ 'clicks for nine pictures', join("\n\n", ('412,96') x 9) . "\n", 'line 17 from standard input begins a ninth picture, and a file takes eight' ],
    [ 'more than clicks could be', "412,96\n" x 700, 'more came from standard input than clicks could be' ],
);
for my $case (@stdin) {
    my ($what, $text, $says) = @$case;
    is(ran($text, 'verify', $locked, '--image', $image), "4||piclock: $says\n", "status 4, clicks on standard input: $what");
}
is(ran("412,96\n1310,540\n88,901\n960,333\n1702,77", 'verify', $locked, '--image', $image), "0|$locked: sound. 6 entries, 11 bytes\n|",
    'a last line with no end to it is a line');
is(ran("412,96\n1310,540\n\n88,901\n960,333\n1702,77\n", 'verify', $locked, '--image', $image),
    "1||piclock: $locked takes 1 picture, and clicks came for 2: they are given once for each picture, in order\n",
    'status 1: a line with nothing on it ends a picture, and clicks for two pictures do not open a file that takes one');
is(ran("412,96\n1310,540\n88,901\n960,333\n1702,77\n\n", 'verify', $locked, '--image', $image), "0|$locked: sound. 6 entries, 11 bytes\n|",
    'a line with nothing on it after the last click ends the one picture there is');
unlike((piclock("412,96\nhere\n", 'verify', $locked, '--image', $image))[2], qr/here/, 'what was on a line that is not a click is not said back');
is(status({ stdin => $lines, apart => 1 }, 'verify', $locked, '--image', $image, '--pick'), 4,
    'status 4: --pick where there is no terminal to pick in, whatever is on standard input');
{
    # The picker draws the picture, so it says first of a picture that it cannot draw, and then of a terminal that is
    # not there. Where the system has no picker at all it says that.
    my $without = 'Clicks can be given without one, as --clicks X,Y:X,Y:... or one X,Y a line on standard input';
    my $here = Picture::Lock::Picker::_here();
    is(ran({ stdin => $lines, apart => 1 }, 'verify', $locked, '--image', $image, '--pick'),
        '4||piclock: ' . ($here ? 'this is not a picture that can be shown here' : 'there is no picker here') . ". $without\n",
        'a picture whose size is read and whose pixels are not is not one a picker can show');
    my $real = "$dir/real.png";
    written($real, slurped('t/data/pixels/png-t2-d8.png'));
    my $shown = "$dir/Shown.plock";
    is(status(undef, 'lock', $tree, '--to', $shown, '--image', $real, '--clicks', '3,4:30,5:10,20:35,25', @cost), 0, 'a tree locked with a picture that can be drawn');
    is(ran({ apart => 1 }, 'verify', $shown, '--image', $real, '--pick'),
        '4||piclock: ' . ($here ? 'there is no terminal to show the picture at' : 'there is no picker here') . ". $without\n",
        'and with no terminal to draw it at, the picker says so, and how clicks are given without one');
    is(ran(undef, 'verify', $shown, '--image', $real, '--clicks', '3,4:30,5:10,20:35,25'), "0|$shown: sound. 6 entries, 11 bytes\n|", 'which opens it');
}

my @machine = (
    [ 'a locked file that is not there', "cannot read $dir/none.plock: $NOT_THERE", 'verify', "$dir/none.plock", @with ],
    [ 'info of one that is not there', "cannot read $dir/none.plock: $NOT_THERE", 'info', "$dir/none.plock" ],
    [ 'a directory that is not there', "cannot read $dir/None: $NOT_THERE", 'lock', "$dir/None", @with, @cost ],
    [ 'a directory to unlock into, whose own directory is not there', "cannot write $dir/no/such/place.partial: $NOT_THERE", 'unlock', $locked, '--to', "$dir/no/such/place", @with ],
);
for my $case (@machine) {
    my ($what, $says, @args) = @$case;
    is(ran(undef, @args), "5||piclock: $says\n", "status 5, the machine: $what");
}

# ---- a passphrase -------------------------------------------------------------------

my $phrased = "$dir/phrased.plock";
is((piclock({ fd => "open sesame\n" }, 'lock', $tree, '--to', $phrased, @with, @cost, '--passphrase-fd', 'FD'))[0], 0, 'lock with a passphrase read from a descriptor');
is(ran(undef, 'info', $phrased) =~ /^passphrase yes$/m ? 'yes' : 'no', 'yes', 'info says the file expects one');
is(ran({ fd => "open sesame\r\n" }, 'verify', $phrased, @with, '--passphrase-fd', 'FD'), "0|$phrased: sound. 6 entries, 11 bytes\n|",
    'it opens with the passphrase, whose line end is no part of it however it is spelt');
is(ran({ fd => 'open sesame' }, 'verify', $phrased, @with, '--passphrase-fd', 'FD'), "0|$phrased: sound. 6 entries, 11 bytes\n|", 'or left off');
is(ran({ fd => "open sesame \n" }, 'verify', $phrased, @with, '--passphrase-fd', 'FD'), "1||piclock: cannot unlock\n", 'status 1: a passphrase with a space more');
is(ran(undef, 'verify', $phrased, @with), "1||piclock: $phrased expects a passphrase as well: --passphrase, or --passphrase-fd N\n", 'status 1: none, where one is expected');
is(Picture::Lock->verify(from => $phrased, image => $image, clicks => \@clicks, passphrase => 'open sesame')->{records}, 6, 'the module opens it with the same passphrase');
for my $case ([ 'an empty passphrase', "\n" ], [ 'no passphrase on the descriptor at all', '' ], [ 'one of 1025 bytes', ('p' x 1025) . "\n" ]) {
    my ($status, $out, $err) = piclock({ fd => $case->[1] }, 'lock', $tree, '--to', "$dir/n.plock", @with, @cost, '--passphrase-fd', 'FD');
    is_deeply([ $status, $out ], [ 4, '' ], "status 4: $case->[0]") or diag $err;
}
is((piclock({ fd => ('p' x 1024) . "\n" }, 'lock', $tree, '--to', "$dir/long.plock", @with, @cost, '--passphrase-fd', 'FD'))[0], 0, 'and one of 1024 bytes is taken');
is(ran({ apart => 1 }, 'verify', $phrased, @with, '--passphrase'),
    "4||piclock: there is no terminal to type a passphrase at. --passphrase-fd N reads one from a descriptor\n",
    'status 4: a passphrase to be typed, where there is no terminal to type it at');

# ---- rekey --------------------------------------------------------------------------

my $copy   = written("$dir/rekeyed.plock", slurped($phrased));
my $fresh  = '100,100:500,500:900,900:1300,300:1700,700';
my @opened = ('--image', $image, '--passphrase-fd', 'FD');
is(ran({ fd => "open sesame\n" }, 'rekey', $copy, @with, '--passphrase-fd', 'FD', "--new-clicks=$fresh", @cost), "0|$copy: rekeyed\n|", 'rekey with new clicks');
ok(!-e "$copy.header-backup", 'leaves no kept header behind it');
is(ran({ fd => "open sesame\n" }, 'verify', $copy, @opened, '--clicks', $fresh), "0|$copy: sound. 6 entries, 11 bytes\n|",
    'the file opens with the new clicks AND THE OLD PASSPHRASE, which was not named anew and so stayed');
is(status(undef, 'verify', $copy, '--image', $image, '--clicks', $fresh), 1, 'and not without it');
is(ran({ fd => "open sesame\n" }, 'verify', $copy, @opened, '--clicks', $colons), "1||piclock: cannot unlock\n", 'nor with the old clicks');
is(ran({ fd => "open sesame\n" }, 'rekey', $copy, @opened, '--clicks', $fresh, '--no-passphrase', @cost), "0|$copy: rekeyed\n|", 'rekey with --no-passphrase');
is(ran(undef, 'verify', $copy, '--image', $image, '--clicks', $fresh), "0|$copy: sound. 6 entries, 11 bytes\n|", 'takes the passphrase off, and the clicks stay');
is(ran(undef, 'rekey', $copy, '--image', $image, '--clicks', $fresh, '--new-image', "$dir/quay.png", @cost),
    "0|$copy: rekeyed\n|piclock: keep $dir/quay.png exactly as it is. The same picture saved again, resized or stripped of its metadata will never open $copy\n",
    'rekey with another picture says to keep that one');
is(ran(undef, 'verify', $copy, '--image', "$dir/quay.png", '--clicks', $fresh), "0|$copy: sound. 6 entries, 11 bytes\n|", 'which now opens it');
is(ran(undef, 'verify', $copy, '--image', $image, '--clicks', $fresh), "1||piclock: cannot unlock\n", 'where the old one does not');
is(ran({ fd => "a new phrase\n" }, 'rekey', $copy, '--image', "$dir/quay.png", '--clicks', $fresh, '--new-passphrase-fd', 'FD', @cost), "0|$copy: rekeyed\n|", 'rekey with a new passphrase from a descriptor');
is(ran({ fd => "a new phrase\n" }, 'verify', $copy, '--image', "$dir/quay.png", '--clicks', $fresh, '--passphrase-fd', 'FD'), "0|$copy: sound. 6 entries, 11 bytes\n|", 'which it then needs');
is(ran({ fd => "a new phrase\n" }, 'rekey', $copy, '--image', "$dir/quay.png", '--clicks', $colons, '--passphrase-fd', 'FD', "--new-clicks=$colons", @cost), "1||piclock: cannot unlock\n",
    'status 1: a rekey that is not given what opens the file');
is(ran({ fd => "a new phrase\n" }, 'rekey', $copy, '--image', "$dir/quay.png", '--clicks', $fresh, '--passphrase-fd', 'FD', '--new-clicks=1,1:2,2:3,3', @cost),
    "3||piclock: a picture takes 4 to 16 clicks\n", 'status 3: a rekey to clicks that cannot be enrolled');
is(ran({ fd => "a new phrase\n" }, 'rekey', $copy, '--image', "$dir/quay.png", '--clicks', $fresh, '--passphrase-fd', 'FD', '--new-clicks=here', @cost),
    "4||piclock: $form\n", 'status 4: a rekey to clicks that are not clicks');
is(ran({ fd => "a new phrase\n" }, 'verify', $copy, '--image', "$dir/quay.png", '--clicks', $fresh, '--passphrase-fd', 'FD'), "0|$copy: sound. 6 entries, 11 bytes\n|", 'after which the file opens as it did');

# ---- taking the directory away ------------------------------------------------------

{
    my $gone = "$dir/Gone";
    mkdir $_ or die "cannot make $_: $!" for $gone, "$gone/deep";
    written("$gone/one", 'one');
    written("$gone/deep/two", 'two');
    my ($status, $out, $err) = piclock(undef, 'lock', $gone, @with, @cost, '--remove');
    # How long the file is hangs on how well the times in the tree pack, which
    # is not the same at every run: it is read from the file.
    my $long = -s "$gone.plock";
    is_deeply([ $status, $out ], [ 0, "$gone.plock: locked. 4 entries, 6 bytes, $long bytes long\n  4 removed, 0 kept\n" ], 'lock --remove says how much it took away');
    ok(!-e $gone, 'and the directory is gone');
    is(ran(undef, 'unlock', "$gone.plock", @with), "0|$gone: 4 entries, 6 bytes\n|", 'and comes back');
    is(slurped("$gone/deep/two"), 'two', 'with what was in it');
}

# ---- a name that a terminal would act on --------------------------------------------

SKIP: {
    my $odd  = "$dir/Named";
    my $name = "a\tb\\c\e[31m";
    mkdir $odd or die "cannot make $odd: $!";
    # Not every disk takes the name. To some a backslash parts one name
    # from the next, and what is made is then not this.
    my $made = '';
    if (eval { written("$odd/$name", 'x'); 1 } && opendir my $in, $odd) {
        $made = join "\0", grep { !/\A\.\.?\z/ } readdir $in;
        closedir $in;
    }
    skip 'this disk takes no name with a tab, a backslash and an escape in it', 2 unless $made eq $name;
    is((piclock(undef, 'lock', $odd, @with, @cost))[0], 0, 'a directory with a tab, a backslash and an escape in a name is locked');
    like((piclock(undef, 'list', "$odd.plock", @with))[1], qr/^f \d{4} 1 \S+ a\\x09b\\x5cc\\x1b\[31m$/m,
        'and list writes those three bytes out, so that a name cannot draw on the terminal or pass for another');
}

# ---- the same, called and not run -----------------------------------------------------

{
    # Standard input is taken from it as well: the command asks whether a
    # person is at it, and says more to one, and whoever starts these tests
    # at a terminal is one.
    my $quiet = sub {
        my (@words) = @_;
        open my $in_was, '<&', \*STDIN or die "cannot keep standard input: $!";
        open my $out_was, '>&', \*STDOUT or die "cannot keep standard output: $!";
        open my $err_was, '>&', \*STDERR or die "cannot keep standard error: $!";
        open STDIN, '<', $null or die "cannot read $null: $!";
        open STDOUT, '>', "$dir/called.out" or die "cannot write: $!";
        open STDERR, '>', "$dir/called.err" or die "cannot write: $!";
        my $status = Picture::Lock::CLI->run(@words);
        open STDIN, '<&', $in_was or die "cannot give standard input back: $!";
        open STDOUT, '>&', $out_was or die "cannot give standard output back: $!";
        open STDERR, '>&', $err_was or die "cannot give standard error back: $!";
        close $_ for $in_was, $out_was, $err_was;
        return join '|', $status, slurped("$dir/called.out"), slurped("$dir/called.err");
    };
    is($quiet->('info', $locked), ran(undef, 'info', $locked), 'Picture::Lock::CLI->run gives the status the command ends with, and writes what it writes');
    is($quiet->('verify', $locked, '--image', $image, '--clicks', join ':', reverse split /:/, $colons), "1||piclock: cannot unlock\n", 'for a refusal too');
    is($quiet->('info', "$dir/notes.txt"), "2||piclock: $dir/notes.txt: not made by Picture::Lock\n", 'and it comes back to its caller, which is not ended');
    like(said(sub { Picture::Lock::CLI->run('info', "a\0b") }), qr/\Arun: a word of a command line may not hold a zero byte\z/, 'a word no shell could give is refused');
}

done_testing;
