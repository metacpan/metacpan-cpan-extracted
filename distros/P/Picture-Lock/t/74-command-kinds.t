#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Cwd ();
use Errno ();
use File::Spec;
use File::Temp ();
use FindBin ();
use POSIX ();
use Picture::Lock;

# The piclock command and what is not a directory locked with one picture:
# one file, bytes from standard input, several pictures, pictures inside the
# locked file, and the rekey of each. What it locks the module unlocks.

plan skip_all => 'this build cannot lock a directory' unless Picture::Lock::_container_supported();
plan skip_all => 'written for the disk of a POSIX system: t/57-windows.t is what Windows runs' if $^O eq 'MSWin32';

my $piclock = File::Spec->catfile(Cwd::abs_path($FindBin::Bin), File::Spec->updir, 'bin', 'piclock');
my @perl    = ($^X, map { '-I' . File::Spec->rel2abs($_) } grep { !ref && -d } @INC);
my $dir     = File::Temp::tempdir(CLEANUP => 1);
my $null    = File::Spec->devnull;

$ENV{LC_ALL} = 'C';
# What the system says of a thing that is not there. The words are the
# system's own and are not the same on every one, so they are asked for, in
# the plain locale the command is run in.
POSIX::setlocale(POSIX::LC_ALL(), 'C');
my $NOT_THERE = do { local $! = Errno::ENOENT(); "$!" };
$Picture::Lock::MEMORY        = 8192;
$Picture::Lock::PASSES        = 1;
$Picture::Lock::MEMORY_INSIDE = 8192;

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
    my $all = <$in>;
    return $all // '';
}

sub names {
    my ($in) = @_;
    opendir my $handle, $in or return '(gone)';
    return join ' ', sort grep { $_ ne '.' && $_ ne '..' } readdir $handle;
}

# One run. Standard input is the bytes given, or nothing. The three streams
# of this process are turned to files for as long as the command runs, and
# put back: it is run with no shell, and its streams are its parent's.
my $runs = 0;
sub piclock {
    my ($given, @args) = @_;
    $given = { stdin => $given } unless ref $given;
    my $stem = "$dir/run" . ++$runs;
    my $in_path = defined $given->{stdin} ? written("$stem.in", $given->{stdin}) : $null;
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
    close $_ for $in_was, $out_was, $err_was;
    my $status = $wait & 127 ? "signal $wait" : $wait >> 8;
    return ($status, slurped("$stem.out"), slurped("$stem.err"));
}

sub ran { my ($status, $out, $err) = piclock(@_); return "$status|$out|$err" }

sub png { my ($width, $height, $rest) = @_; return "\x89PNG\r\n\x1a\n" . pack('N a4 N N', 13, 'IHDR', $width, $height) . $rest }

sub colons { return join ':', map { "$_->[0],$_->[1]" } @_ }
sub lines  { return join '', map { "$_->[0],$_->[1]\n" } @_ }

my %bytes = (harbour => png(1920, 1080, 'a harbour'), cat => png(800, 600, 'a cat'), map => png(1600, 900, 'a map'));
written("$dir/$_.png", $bytes{$_}) for keys %bytes;
my ($harbour, $cat, $map) = map { "$dir/$_.png" } qw(harbour cat map);
my @five  = ([ 412, 96 ], [ 1310, 540 ], [ 88, 901 ], [ 960, 333 ], [ 1702, 77 ]);
my @on    = ([ [ 412, 96 ], [ 1310, 540 ], [ 88, 901 ] ], [ [ 40, 60 ], [ 300, 220 ] ], [ [ 700, 410 ], [ 150, 135 ], [ 1030, 567 ], [ 886, 195 ] ]);
my @run   = map { @$_ } @on;
my @cost  = ('--memory', 8, '--passes', 1);
my @one   = ('--image', $harbour, '--clicks', colons(@five));
my @three = ((map { ('--image', $_) } $harbour, $cat, $map), (map { ('--clicks', colons(@$_)) } @on));
my @images = map { ('--image', $_) } $harbour, $cat, $map;
my $KEEP_ONE   = "piclock: keep $harbour exactly as it is. The same picture saved again, resized or stripped of its metadata will never open ";
my $KEEP_THREE = "piclock: keep the 3 pictures exactly as they are, and their order: $harbour, then $cat, then $map. A picture saved again, resized or stripped of its metadata will never open ";
my $INSIDE     = ': anyone who has that file can see them, and the clicks are all that keep it shut';

# ---- one file -------------------------------------------------------------------- #

my $notes = join '', map { "line $_ of the notes\n" } 1 .. 500;
written("$dir/notes.txt", $notes);
chmod 0640, "$dir/notes.txt";
utime 1_700_000_000, 1_700_000_000, "$dir/notes.txt";
{
    my $locked = "$dir/notes.txt.plock";
    my ($status, $out, $err) = piclock(undef, 'lock', "$dir/notes.txt", @one, @cost);
    my $long = -s $locked;
    is("$status|$out|$err", "0|$locked: locked. one file, " . length($notes) . " bytes, $long bytes long\n|$KEEP_ONE$locked\n",
        'lock FILE makes FILE.plock, says it holds one file, and says to keep the picture');
    is(names($dir) =~ /\bnotes\.txt\b/ ? 'there' : 'gone', 'there', 'the file is left where it was');
    is(ran(undef, 'verify', $locked, @one), "0|$locked: sound. one file, " . length($notes) . " bytes\n|", 'verify says it is sound, and what it holds');
    is(ran(undef, 'list', $locked, @one), "0|f 0640 " . length($notes) . " 2023-11-14T22:13:20Z notes.txt\n|", 'list is one line: a file, its mode, its size, its time, and the name it kept');
    like(ran(undef, 'info', $locked), qr/\A0\|version    1\nholds      one file\nname       kept\nmemory     8192\n.*^pictures   1\ninside     no\nradius     13\nclicks     5\n/ms, 'info says it holds one file, and that the file keeps its name');
    is(ran(undef, 'unlock', $locked, @one), "3||piclock: $dir/notes.txt is there already\n", 'status 3: unlock makes the file under its own name beside the locked file, and that name is taken');
    is(ran(undef, 'unlock', $locked, '--to', "$dir/back.txt", @one), "0|$dir/back.txt: one file, " . length($notes) . " bytes\n|", 'unlock --to makes the file under another name');
    is(slurped("$dir/back.txt"), $notes, 'which holds what was locked');

    # A locked file by any name gives its file back under the name it was
    # locked with: beside itself, or in the directory --to names.
    mkdir "$dir/away" or die "cannot make $dir/away: $!";
    written("$dir/away/vault", slurped($locked));
    is(ran(undef, 'unlock', "$dir/away/vault", @one), "0|$dir/away/notes.txt: one file, " . length($notes) . " bytes\n|",
        'unlock of a locked file by another name, with no .plock, makes the file under its own name beside it');
    is(join(' ', (slurped("$dir/away/notes.txt") eq $notes ? 'whole' : 'not whole'), sprintf('%04o', (stat "$dir/away/notes.txt")[2] & 07777), (stat "$dir/away/notes.txt")[9]),
        'whole 0640 1700000000', 'with its bytes, its mode and its time');
    is(names("$dir/away"), 'notes.txt vault', 'and nothing else is left there');
    is(ran(undef, 'unlock', "$dir/away/vault", @one), "3||piclock: $dir/away/notes.txt is there already\n", 'status 3: a second time, that name is taken');
    mkdir "$dir/into" or die "cannot make $dir/into: $!";
    is(ran(undef, 'unlock', $locked, '--to', "$dir/into", @one), "0|$dir/into/notes.txt: one file, " . length($notes) . " bytes\n|",
        'unlock --to a directory that is there makes the file in it, under its own name');
    is(slurped("$dir/into/notes.txt"), $notes, 'which holds what was locked');
    is(ran(undef, 'unlock', $locked, '--to', "$dir/into", @one), "3||piclock: $dir/into/notes.txt is there already\n", 'status 3: and not a second time');
    is(ran(undef, 'unlock', $locked, '--to', "$dir/into", '--image', $harbour, '--clicks', colons(reverse @five)), "1||piclock: cannot unlock\n", 'status 1: the clicks in another order');
    is(names("$dir/into"), 'notes.txt', 'and nothing is made for them');

    # A file that was locked before a file kept its name has none, and is
    # unlocked as it always was.
    written("$dir/old.plock", slurped('t/data/locked-file.piclock'));
    like(ran(undef, 'info', "$dir/old.plock"), qr/\A0\|version    1\nholds      one file\nname       not kept\n/, 'info says of a file locked with no name that none is kept');
    is(ran(undef, 'list', "$dir/old.plock", @one), "0|f 0640 1431 2023-11-14T22:13:25Z .\n|", 'list has it by no name');
    is(ran(undef, 'unlock', "$dir/old.plock", '--to', "$dir/into", @one), "3||piclock: $dir/into is there already\n", 'status 3: a directory that is there is a name that is taken, for it');
    is(ran(undef, 'unlock', "$dir/old.plock", @one), "0|$dir/old: one file, 1431 bytes\n|", 'and unlock takes the .plock off its name');
    written("$dir/old-by-another-name", slurped('t/data/locked-file.piclock'));
    is(ran(undef, 'unlock', "$dir/old-by-another-name", @one), "4||piclock: $dir/old-by-another-name does not end in .plock: say which directory with --to\n",
        'status 4: with no .plock to take off, it has to be told where to go');
    is(join(' ', sprintf('%04o', (stat "$dir/back.txt")[2] & 07777), (stat "$dir/back.txt")[9]), '0640 1700000000', 'with its mode and its time');
    is(ran(undef, 'unlock', $locked, '--to', '-', @one), "3||piclock: $locked holds one file, and only bytes go to standard output: say where it goes with --to\n",
        'status 3: a file is not written to standard output');
    is(Picture::Lock->verify(from => $locked, image => $harbour, clicks => \@five)->{holds}, 'file', 'the module reads what the command locked');
    is(ran(undef, 'lock', "$dir/notes.txt", @one, @cost, '--remove'), "4||piclock: --remove is for a directory\n", 'status 4: --remove with a file');
    like(ran(undef, 'lock', "$dir/none.txt", @one, @cost), qr/\A5\|\|piclock: cannot read \Q$dir\E\/none\.txt: \Q$NOT_THERE\E\n\z/, 'status 5: what is not there');
}

# ---- bytes from standard input, and to standard output --------------------------- #

{
    my $secret = "bytes of any kind\0\xff\n" . join '', map { chr($_ % 251) } 1 .. 5000;
    my $locked = "$dir/secret.plock";
    my ($status, $out, $err) = piclock($secret, 'lock', '-', '--to', $locked, @one, @cost);
    is("$status|$out|$err", "0|$locked: locked. " . length($secret) . ' bytes, ' . (-s $locked) . " bytes long\n|$KEEP_ONE$locked\n",
        'lock - locks what comes from standard input into the file --to names');
    is(ran(undef, 'unlock', $locked, '--to', '-', @one), "0|$secret|", 'unlock --to - writes it to standard output, and nothing else');
    is(ran(undef, 'verify', $locked, @one), "0|$locked: sound. " . length($secret) . " bytes\n|", 'verify says how many bytes it holds');
    is(ran(undef, 'list', $locked, @one), '0|b ---- ' . length($secret) . " - .\n|", 'list is one line, of bytes that have no mode and no time');
    like(ran(undef, 'info', $locked), qr/^holds      bytes$/m, 'info says it holds bytes');
    is(ran(undef, 'unlock', $locked, @one), "0|$dir/secret: " . length($secret) . " bytes\n|", 'unlock with no --to writes them to a file');
    is(slurped("$dir/secret"), $secret, 'which holds them');
    is(sprintf('%04o', (stat "$dir/secret")[2] & 07777), '0600', 'and is its owner\'s alone');
    ok(Picture::Lock->unlock(from => $locked, image => $harbour, clicks => \@five) eq $secret, 'the module unlocks what the command locked');
    is(ran('', 'lock', '-', '--to', "$dir/empty.plock", @one, @cost) =~ /\A0\|\Q$dir\E\/empty\.plock: locked\. 0 bytes, / ? 'locked' : 'not', 'locked', 'no bytes at all are locked');
    is(ran(undef, 'unlock', "$dir/empty.plock", '--to', '-', @one), '0||', 'and come back as none');
    is(ran($secret, 'lock', '-', @one, @cost), "4||piclock: lock - takes what it locks from standard input, and needs --to FILE\n", 'status 4: lock - with no --to');
    like(ran({ stdin => $secret, apart => 1 }, 'lock', '-', '--to', "$dir/x.plock", '--image', $harbour, @cost),
        qr/\A4\|\|piclock: .*Clicks can be given without one, as --clicks/s,
        'status 4: with what is locked on standard input the clicks are not read from it, and with no terminal there is no picker to ask');
    ok(!-e "$dir/x.plock", 'and nothing is made');

    mkdir "$dir/Tree" or die "cannot make $dir/Tree: $!";
    written("$dir/Tree/a", 'held');
    piclock(undef, 'lock', "$dir/Tree", @one, @cost);
    is(ran(undef, 'unlock', "$dir/Tree.plock", '--to', '-', @one), "3||piclock: $dir/Tree.plock holds a directory, and only bytes go to standard output: say where it goes with --to\n",
        'status 3: a directory is not written to standard output');
}

# ---- several pictures ------------------------------------------------------------- #

{
    my $locked = "$dir/three.plock";
    my ($status, $out, $err) = piclock(undef, 'lock', "$dir/notes.txt", '--to', $locked, @three, @cost);
    is("$status|$err", "0|$KEEP_THREE$locked\n", 'lock with --image three times takes three pictures, and says to keep them and their order');
    like(ran(undef, 'info', $locked), qr/^pictures   3\ninside     no\npicture 1  3 clicks, radius 13\npicture 2  2 clicks, radius 13\npicture 3  4 clicks, radius 13\npassphrase no$/m,
        'info says how many pictures the file takes, and the clicks and the radius of each');
    my $sound = "0|$locked: sound. one file, " . length($notes) . " bytes\n|";
    is(ran(undef, 'verify', $locked, @three), $sound, 'it opens with the three pictures and the clicks of each');
    is(ran(undef, 'verify', $locked, @images, '--clicks', colons(@run)), $sound, 'with the clicks of all of them given once, which the file deals out');
    is(ran(join("\n", map { lines(@$_) } @on), 'verify', $locked, @images), $sound, 'with clicks on standard input, a line with nothing on it between two pictures');
    is(ran(lines(@run), 'verify', $locked, @images), $sound, 'and with clicks on standard input as one run');
    ok(Picture::Lock->verify(from => $locked, pictures => [ map { { image => $_->[0], clicks => $_->[1] } } [ $harbour, $on[0] ], [ $cat, $on[1] ], [ $map, $on[2] ] ]),
        'the module opens what the command locked');

    is(ran(undef, 'verify', $locked, '--image', $harbour, '--image', $cat, '--clicks', colons(@run)),
        "1||piclock: $locked takes 3 pictures, and 2 were given: --image once for each, in order\n", 'status 1: two pictures for a file that takes three');
    is(ran(undef, 'verify', $locked, @one), "1||piclock: $locked takes 3 pictures, and 1 was given: --image once for each, in order\n", 'status 1: one');
    is(ran(undef, 'verify', $locked, @images, '--clicks', colons(@{ $on[0] }), '--clicks', colons(@{ $on[1] }, @{ $on[2] })),
        "1||piclock: $locked takes 3 pictures, and clicks came for 2: they are given once for each picture, in order\n", 'status 1: clicks for two pictures');
    is(ran(undef, 'verify', $locked, @images, '--clicks', colons(@run[ 0 .. 7 ])), "1||piclock: not the number of clicks this takes\n", 'status 1: a run one click short');
    is(ran(undef, 'verify', $locked, @images, '--clicks', colons(reverse @run)), "1||piclock: cannot unlock\n", 'status 1: the right clicks in another order');
    is(ran(undef, 'verify', $locked, '--image', $map, '--image', $cat, '--image', $harbour, '--clicks', colons(@run)), "1||piclock: cannot unlock\n",
        'status 1: the right pictures in another order');
    is(ran(undef, 'verify', $locked), "4||piclock: verify needs --image\n", 'status 4: no picture for a file that keeps its pictures outside');

    is(ran(undef, 'lock', "$dir/notes.txt", '--to', "$dir/x.plock", '--image', $harbour, '--image', $cat, '--clicks', colons(@run), @cost),
        "4||piclock: clicks came for 1 picture, and 2 were named: they are given once for each picture, in order\n", 'status 4: new clicks given once for two pictures');
    is(ran(undef, 'lock', "$dir/notes.txt", '--to', "$dir/x.plock", '--image', $harbour, '--image', $cat, '--clicks', colons(@{ $on[0] }), '--clicks', colons(@{ $on[1] }), '--radius', 13, @cost),
        "4||piclock: --radius is for one picture: each picture of several has its own, from its size\n", 'status 4: one radius for two pictures');
    is(ran(undef, 'lock', "$dir/notes.txt", '--to', "$dir/x.plock", (map { ('--image', $harbour) } 1 .. 9), '--clicks', colons(@five), @cost),
        "4||piclock: a file takes at most 8 pictures, and --image was given more often\n", 'status 4: nine pictures');
    is(ran(undef, 'lock', "$dir/notes.txt", '--to', "$dir/x.plock", '--image', $harbour, '--image', $cat, '--clicks', '10,10:500,500', '--clicks', '20,20', @cost),
        "3||piclock: several pictures take at least 4 clicks in all, and each picture 1 to 16\n", 'status 3: three clicks in all on two pictures');
    ok(!-e "$dir/x.plock" && !-e "$dir/x.plock.partial", 'and nothing was made for any of them');
}

# ---- pictures inside the file ------------------------------------------------------ #

{
    my $locked = "$dir/baked.plock";
    my ($status, $out, $err) = piclock(undef, 'lock', "$dir/notes.txt", '--to', $locked, @three, '--bake', @cost);
    is("$status|$err", "0|piclock: the pictures are inside $locked$INSIDE\n", 'lock --bake puts the pictures inside the file, and says what that gives up');
    like(ran(undef, 'info', $locked), qr/^pictures   3\ninside     yes\npicture 1  3 clicks, radius 13, 33 bytes\npicture 2  2 clicks, radius 13, 29 bytes\npicture 3  4 clicks, radius 13, 29 bytes$/m,
        'info says they are inside, and how long each is');
    my $sound = "0|$locked: sound. one file, " . length($notes) . " bytes\n|";
    is(ran(undef, 'verify', $locked, '--clicks', colons(@run)), $sound, 'it opens with clicks alone, given as one run');
    is(ran(undef, 'verify', $locked, map { ('--clicks', colons(@$_)) } @on), $sound, 'or once for each picture');
    is(ran(lines(@run), 'verify', $locked), $sound, 'or on standard input');
    is(ran(lines(@run), 'unlock', $locked, '--to', "$dir/baked.txt"), "0|$dir/baked.txt: one file, " . length($notes) . " bytes\n|", 'and unlock with nothing but the clicks is the whole command');
    is(slurped("$dir/baked.txt"), $notes, 'which gives back what was locked');
    is(ran(undef, 'verify', $locked, @three), "1||piclock: $locked has its pictures inside it, and takes no --image\n", 'status 1: given a picture, it has its own');
    is(ran(undef, 'verify', $locked, '--clicks', colons(reverse @run)), "1||piclock: cannot unlock\n", 'status 1: the clicks in another order');
    is(ran(undef, 'verify', $locked, '--clicks', colons(@run[ 0 .. 7 ])), "1||piclock: not the number of clicks this takes\n", 'status 1: a run one click short');
    is(ran('', 'verify', $locked), "4||piclock: no clicks came from standard input. piclock --help says more\n", 'status 4: no clicks at all');
    like(ran({ apart => 1 }, 'verify', $locked, '--pick'), qr/\A4\|\|piclock: .*Clicks can be given without one, as --clicks/s,
        'status 4: asked to show its pictures where there is no terminal, it says how clicks are given without one');

    mkdir "$dir/out" or die "cannot make $dir/out: $!";
    is(ran(undef, 'pictures', $locked, '--to', "$dir/out"), "0|$dir/out/picture-1.png: 33 bytes\n$dir/out/picture-2.png: 29 bytes\n$dir/out/picture-3.png: 29 bytes\n|",
        'pictures writes the pictures a file has inside it, in order');
    is_deeply([ map { slurped("$dir/out/picture-$_.png") } 1 .. 3 ], [ @bytes{qw(harbour cat map)} ], 'each byte for byte');
    is(ran(undef, 'pictures', $locked, '--to', "$dir/out"), "3||piclock: $dir/out/picture-1.png is there already\n", 'status 3: it writes over nothing');
    is(ran(undef, 'pictures', $locked, '--to', "$dir/nowhere"), "5||piclock: cannot write $dir/nowhere/picture-1.png: $NOT_THERE\n", 'status 5: a directory that is not there');
    is(ran(undef, 'pictures', "$dir/three.plock"), "0|$dir/three.plock keeps its pictures outside: there are none in it\n|", 'a file that keeps its pictures outside has none to write');
    is(ran(undef, 'pictures', "$dir/notes.txt"), "2||piclock: $dir/notes.txt: not made by Picture::Lock\n", 'status 2: what is not a locked file');

    my @seven = ('--image', $harbour, '--image', $map, '--clicks', colons(@{ $on[0] }), '--clicks', colons(@{ $on[2] }));
    is(ran(undef, 'lock', "$dir/notes.txt", '--to', "$dir/x.plock", @seven, '--bake', @cost),
        "3||piclock: with its pictures inside and no passphrase a file takes at least 8 clicks\n", 'status 3: seven clicks with the pictures inside and no passphrase');
    is((piclock({ stdin => undef }, 'lock', "$dir/notes.txt", '--to', "$dir/seven.plock", @seven, @cost))[0], 0, 'seven are taken where the pictures stay outside');
    {
        open my $out, '>:raw', "$dir/large.png" or die "cannot write $dir/large.png: $!";
        print {$out} png(1920, 1080, '');
        seek $out, 32 * 1024 * 1024, 0;
        print {$out} 'x';
        close $out or die "cannot write $dir/large.png: $!";
        is(ran(undef, 'lock', "$dir/notes.txt", '--to', "$dir/x.plock", '--image', "$dir/large.png", '--clicks', colons(@five), '--bake', @cost),
            "3||piclock: $dir/large.png cannot go inside: a picture that does is 1 byte to 32 MiB\n", 'status 3: a picture of more than 32 MiB cannot go inside');
        unlink "$dir/large.png";
    }
    ok(!-e "$dir/x.plock" && !-e "$dir/x.plock.partial", 'and nothing was made');
}

# ---- rekey ------------------------------------------------------------------------- #

{
    my $file = "$dir/rekeyed.plock";
    piclock(undef, 'lock', "$dir/notes.txt", '--to', $file, @one, @cost);
    my $sound = "0|$file: sound. one file, " . length($notes) . " bytes\n|";
    my @others = ([ 100, 100 ], [ 500, 500 ], [ 900, 900 ], [ 1300, 300 ], [ 1700, 700 ]);

    is(ran(undef, 'rekey', $file, @one, '--new-clicks=' . colons(@others), @cost), "0|$file: rekeyed\n|", 'a file that holds one file is given new clicks');
    is(ran(undef, 'verify', $file, '--image', $harbour, '--clicks', colons(@others)), $sound, 'which open it');
    is(names($dir) =~ /rekeyed\.plock\./ ? 'something' : 'nothing', 'nothing', 'and nothing is left beside it');

    is(ran(undef, 'rekey', $file, '--image', $harbour, '--clicks', colons(@others), (map { ('--new-image', $_) } $harbour, $cat, $map), (map { '--new-clicks=' . colons(@$_) } @on), @cost),
        "0|$file: rekeyed\n|$KEEP_THREE$file\n", 'it is rekeyed from one picture to three, and told to keep them and their order');
    is(ran(undef, 'verify', $file, @three), $sound, 'which open it');

    is(ran(undef, 'rekey', $file, @three, '--bake', @cost), "0|$file: rekeyed\n|piclock: the pictures are inside $file$INSIDE\n", 'its pictures are put inside it, and what that gives up is said');
    is(ran(undef, 'verify', $file, '--clicks', colons(@run)), $sound, 'and clicks alone open it');
    is(ran(undef, 'rekey', $file, '--clicks', colons(@run), '--new-passphrase-fd', 'none', @cost), "4||piclock: --new-passphrase-fd is the number of a descriptor that is open\n", 'status 4: a descriptor that is a word');
    is(ran(undef, 'rekey', $file, '--clicks', colons(@run), '--no-bake', @cost), "0|$file: rekeyed\n|", 'they are taken out again, by clicks alone');
    like(ran(undef, 'info', $file), qr/^pictures   3\ninside     no$/m, 'as info then says');
    is(ran(undef, 'verify', $file, @three), $sound, 'and the pictures brought to it open it');

    is(ran(undef, 'rekey', $file, @three, '--new-image', $harbour, '--new-clicks=' . colons(@five), @cost), "0|$file: rekeyed\n|$KEEP_ONE$file\n", 'and it is rekeyed from three pictures to one');
    is(ran(undef, 'verify', $file, @one), $sound, 'which opens it');

    my $before = slurped($file);
    my @refused = (
        [ 4, '--bake puts the pictures inside and --no-bake takes them out: it is one or the other', @one, '--bake', '--no-bake' ],
        [ 4, 'the new pictures are not as many as the old, so they need clicks of their own: --new-clicks', @one, '--new-image', $harbour, '--new-image', $cat ],
        [ 4, 'clicks came for 1 picture, and 2 were named: they are given once for each picture, in order', @one, '--new-image', $harbour, '--new-image', $cat, '--new-clicks=' . colons(@five) ],
        [ 4, '--new-clicks is given with the clicks, once for each picture, or once with none to be asked for them', @one, '--new-clicks', '--new-clicks=' . colons(@five) ],
        [ 4, '--radius is for one picture: each picture of several has its own, from its size', @one, '--new-image', $harbour, '--new-image', $cat,
            '--new-clicks=' . colons(@{ $on[0] }), '--new-clicks=' . colons(@{ $on[1] }), '--radius', 13 ],
        [ 3, 'with its pictures inside and no passphrase a file takes at least 8 clicks', @one, '--bake' ],
        [ 1, 'cannot unlock', '--image', $harbour, '--clicks', colons(@others), '--new-clicks=' . colons(@five) ],
        [ 1, "$file takes 1 picture, and 3 were given: --image once for each, in order", @three ],
    );
    for my $case (@refused) {
        my ($status, $says, @args) = @$case;
        is(ran(undef, 'rekey', $file, @args, @cost), "$status||piclock: $says\n", "status $status: $says");
    }
    ok(slurped($file) eq $before, 'the file is as it was after every one of them');
    like(ran({ apart => 1 }, 'rekey', $file, @one, '--new-clicks', @cost), qr/\A4\|\|piclock: .*Clicks can be given without one, as --clicks/s,
        'status 4: new clicks asked for where there is no terminal');
}

done_testing;
