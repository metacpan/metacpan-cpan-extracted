#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Temp ();
use POSIX ();
use Picture::Lock;
use Crypt::Symmetric::Primitives;

# A directory into a locked file and back, and what every failure leaves.
# The promise of this phase is that no step leaves the owner with less than
# they had, so most of what is asked here is asked of the disk afterwards.

plan skip_all => 'this build cannot lock a directory' unless Picture::Lock::_container_supported();
plan skip_all => 'written for the disk of a POSIX system: t/57-windows.t is what Windows runs' if $^O eq 'MSWin32';

$Picture::Lock::MEMORY = 8192;
$Picture::Lock::PASSES = 1;

my $scratch = File::Temp::tempdir(CLEANUP => 1);
my $serial  = 0;
my @pic     = (image_bytes => 'the picture', width => 1920, height => 1080);
my $clicks  = [ [ 412, 96 ], [ 1310, 540 ], [ 88, 901 ], [ 960, 333 ], [ 1702, 77 ] ];
my $others  = [ [ 100, 100 ], [ 500, 500 ], [ 900, 900 ], [ 1300, 300 ], [ 1700, 700 ] ];
my @secret  = (@pic, clicks => $clicks);
my $PARTIAL = qr/\.partial is there: a run that did not finish left it/;

sub fresh {
    my $dir = "$scratch/d" . ++$serial;
    mkdir $dir or die "cannot make $dir: $!";
    return $dir;
}

sub put {
    my ($path, $bytes) = @_;
    open my $out, '>:raw', $path or die "cannot write $path: $!";
    print {$out} $bytes;
    close $out or die "cannot write $path: $!";
    return;
}

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    return $bytes // '';
}

sub names {
    my ($dir) = @_;
    opendir my $handle, $dir or return '(gone)';
    return join ' ', sort grep { $_ ne '.' && $_ ne '..' } readdir $handle;
}

# Bytes that no codec makes shorter, the same at every run.
my $state = 5150;
sub noise {
    my ($count) = @_;
    my $out = '';
    while (length($out) < $count) {
        # The product is past what a perl whose integers are 32 bits holds whole,
        # so it is made in two halves. The numbers are the same on every perl.
        my ($high, $low) = ($state >> 16, $state & 0xFFFF);
        $state = (($high * 1103515245 % 32768) * 65536 + $low * 1103515245 + 12345) % 2147483648;
        $out .= pack 'n', $state >> 15;
    }
    return substr $out, 0, $count;
}
my $big = noise(150_000);

# A tree with a little of everything that is kept.
sub tree {
    my $dir = fresh() . '/tree';
    mkdir $_ or die "cannot make $_: $!" for $dir, "$dir/sub", "$dir/sub/deep", "$dir/empty";
    put("$dir/a.txt", "hello\n");
    put("$dir/sub/big", $big);
    put("$dir/sub/text", join '', map { "line $_ of some text\n" } 1 .. 3000);
    put("$dir/sub/deep/zero", '');
    symlink 'a.txt', "$dir/link" or die "cannot link: $!";
    symlink '/nowhere/at/all', "$dir/sub/out" or die "cannot link: $!";
    chmod 0400, "$dir/a.txt";
    chmod 0750, "$dir/sub/deep";
    utime 1_234_567_890, 1_234_567_890, "$dir/a.txt", "$dir/sub/deep";
    return $dir;
}

# What is in a directory, by this test's own walk.
sub seen {
    my ($dir, $under) = @_;
    $under //= '';
    my %all;
    opendir my $handle, $dir or return { '(gone)' => 1 };
    for my $name (sort grep { $_ ne '.' && $_ ne '..' } readdir $handle) {
        my $path = "$dir/$name";
        my $rel  = length $under ? "$under/$name" : $name;
        my @st   = lstat $path;
        if (-l _) {
            $all{$rel} = 'link to ' . readlink $path;
        }
        elsif (-d _) {
            $all{$rel} = sprintf 'directory %04o at %d', $st[2] & 07777, $st[9];
            %all = (%all, %{ seen($path, $rel) });
        }
        elsif (-f _) {
            $all{$rel} = sprintf 'file %04o at %d of %d: %s', $st[2] & 07777, $st[9], $st[7],
                unpack 'H*', Crypt::Symmetric::Primitives::blake2b(slurp($path), 16);
        }
        else {
            # A pipe is not opened: to open one is to wait.
            $all{$rel} = sprintf 'something else %04o', $st[2] & 07777;
        }
    }
    return \%all;
}

# All that was seen, as one line that two sightings can be compared by.
sub flat { my ($all) = @_; return join '|', map { "$_=$all->{$_}" } sort keys %$all }

# How a call ended: 'done', or what it died saying, with the place cut off.
sub ended {
    my ($code) = @_;
    return 'done' if eval { $code->(); 1 };
    (my $said = $@) =~ s/ at \S+ line \d+\.\n\z//;
    $said =~ s/\Q$scratch\E\/d\d+\///g;
    return $said;
}

# ---- there and back ---------------------------------------------------------- #

my $tree   = tree();
my $before = seen($tree);
my $home   = fresh();
my $file   = "$home/tree.piclock";
my $made   = Picture::Lock->lock(directory => $tree, to => $file, @secret);

is(join(' ', map { "$_ $made->{$_}" } 'records', 'bytes'), 'records 10 bytes ' . (6 + 150_000 + length slurp("$tree/sub/text")),
    'a directory is locked: ten entries, and every byte of its files');
is(names($home), 'tree.piclock', 'one file is left where it was asked for, and nothing beside it');
is($made->{length}, -s $file, 'lock says how long the file is');
is_deeply($made->{told}, [], 'and has nothing to tell of');
is_deeply(seen($tree), $before, 'the directory is as it was');
is(sprintf('%04o', (stat $file)[2] & 07777), '0600', 'the file is its owner\'s alone');
my $locked = slurp($file);

{
    my $info = Picture::Lock->info($file);
    is(join(' ', map { my $said = $info->{$_}; "$_ " . (ref $said ? join('+', map { "$_->{clicks} of radius $_->{radius}" } @$said) : $said) } sort keys %$info),
        'affordable 1 chunks ' . (int((length($locked) - 307) / 65552) + 1) . ' clicks 5 holds directory inside 0 lanes 1 length ' . length($locked)
        . ' memory 8192 named 0 passes 1 passphrase 0 pictures 5 of radius 13 radius 13 version 1',
        'info says what the header says in the clear, and how long the file is');
    my $whole = Picture::Lock->verify(from => $file, @secret);
    is_deeply($whole, { records => 10, bytes => $made->{bytes}, length => length $locked, holds => 'directory' }, 'verify reads it whole and says the same');
    my $list = Picture::Lock->list(from => $file, @secret);
    my %listed = map {
        $_->{path} => $_->{type} eq 'link' ? "link to $_->{target}"
            : $_->{type} eq 'directory' ? sprintf('directory %04o at %d', $_->{mode}, $_->{mtime})
            : sprintf('file %04o at %d of %d', $_->{mode}, $_->{mtime}, $_->{size})
    } @$list;
    is(delete $listed{''}, sprintf('directory %04o at %d', (stat $tree)[2] & 07777, (stat $tree)[9]), 'list gives the directory itself first, by no name');
    is_deeply(\%listed, { map { my $plain = $before->{$_}; $plain =~ s/: [0-9a-f]+\z//; ($_ => $plain) } keys %$before },
        'and every entry as the directory has it: kind, mode, time, size, and where a link leads');
    is(join(' ', map { $_->{path} } @$list), ' a.txt empty link sub sub/big sub/deep sub/deep/zero sub/out sub/text', 'in the order of the tree');

    my $back = Picture::Lock->unlock(from => $file, to => "$home/back", @secret);
    is_deeply($back, { records => 10, bytes => $made->{bytes}, holds => 'directory', times => 0, told => [] }, 'it is unlocked into a new directory');
    is_deeply(seen("$home/back"), $before, 'which holds what the first did: every name, kind, mode, time, byte and link');
    is(join(' ', (stat "$home/back")[2] & 07777, (stat "$home/back")[9]), join(' ', (stat $tree)[2] & 07777, (stat $tree)[9]),
        'and has its mode and its time');
    is(names($home), 'back tree.piclock', 'nothing else is left beside it');
    ok(slurp($file) eq $locked, 'the locked file was read and not changed');
}

# ---- the wrong secret --------------------------------------------------------- #

{
    my @near  = map { [ $_->[0] + 13, $_->[1] - 13 ] } @$clicks;
    my @far   = ([ $clicks->[0][0] + 14, $clicks->[0][1] ], @{$clicks}[ 1 .. 4 ]);
    my %wrong = (
        'one click 14 pixels off'  => [ @pic, clicks => \@far ],
        'the clicks in another order' => [ @pic, clicks => [ reverse @$clicks ] ],
        'another picture'          => [ image_bytes => 'another picture', width => 1920, height => 1080, clicks => $clicks ],
        'a picture of another size' => [ image_bytes => 'the picture', width => 300, height => 200, clicks => [ map { [ $_->[0] % 300, $_->[1] % 200 ] } @$clicks ] ],
    );
    for my $what (sort keys %wrong) {
        is(ended(sub { Picture::Lock->unlock(from => $file, to => "$home/no", @{ $wrong{$what} }) }), 'cannot unlock', "$what: cannot unlock");
        is(ended(sub { Picture::Lock->verify(from => $file, @{ $wrong{$what} }) }), 'cannot unlock', 'nor verify');
        is(ended(sub { Picture::Lock->list(from => $file, @{ $wrong{$what} }) }), 'cannot unlock', 'nor list');
    }
    is(names($home), 'back tree.piclock', 'and none of those made anything');
    is(ended(sub { Picture::Lock->unlock(from => $file, to => "$home/near", @pic, clicks => \@near) }), 'done', 'every click 13 pixels off opens it');
    is(ended(sub { Picture::Lock->unlock(from => $file, to => "$home/four", @pic, clicks => [ @{$clicks}[ 0 .. 3 ] ]) }),
        'not the number of clicks this takes', 'four clicks are not the number it takes, which the header says in the clear');
    is(ended(sub { Picture::Lock->unlock(from => $file, to => "$home/said", @secret, passphrase => 'a passphrase') }),
        'a passphrase is expected and none was given, or one was given and none is expected', 'a passphrase where none was used is said to be one');

    my $with = "$home/with.piclock";
    Picture::Lock->lock(directory => $tree, to => $with, @secret, passphrase => 'a passphrase');
    is(Picture::Lock->info($with)->{passphrase}, 1, 'a file locked with a passphrase says it expects one');
    is(ended(sub { Picture::Lock->verify(from => $with, @secret, passphrase => 'another') }), 'cannot unlock', 'another passphrase cannot unlock it');
    is(ended(sub { Picture::Lock->verify(from => $with, @secret, passphrase => 'a passphrase') }), 'done', 'and the right one does');
}

# ---- a name that is taken ----------------------------------------------------- #

{
    my $dir = fresh();
    put("$dir/taken", 'what was there');
    mkdir "$dir/held" or die $!;
    put("$dir/held/inside", 'what was in it');
    is(ended(sub { Picture::Lock->lock(directory => $tree, to => "$dir/taken", @secret) }), 'taken is there already', 'lock does not write over a file');
    is(ended(sub { Picture::Lock->lock(directory => $tree, to => "$dir/held", @secret) }), 'held is there already', 'nor over a directory');
    is(ended(sub { Picture::Lock->unlock(from => $file, to => "$dir/held", @secret) }), 'held is there already', 'unlock does not fill a directory that is there');
    is(ended(sub { Picture::Lock->unlock(from => $file, to => "$dir/taken", @secret) }), 'taken is there already', 'nor take the name of a file');
    symlink 'nowhere', "$dir/dangling" or die $!;
    is(ended(sub { Picture::Lock->lock(directory => $tree, to => "$dir/dangling", @secret) }), 'dangling is there already', 'a link that leads nowhere is a name that is taken');
    put("$dir/new.partial", 'left by a run');
    like(ended(sub { Picture::Lock->lock(directory => $tree, to => "$dir/new", @secret) }), qr/\Anew$PARTIAL/, 'lock stops at a partial file that is there, and names it');
    like(ended(sub { Picture::Lock->unlock(from => $file, to => "$dir/new", @secret) }), qr/\Anew$PARTIAL/, 'and so does unlock');
    is(join(' | ', names($dir), slurp("$dir/taken"), slurp("$dir/held/inside"), slurp("$dir/new.partial")),
        'dangling held new.partial taken | what was there | what was in it | left by a run', 'everything that was there is as it was');
}

# ---- a file that is damaged, or is not one ------------------------------------ #

{
    my $dir = fresh();
    my $chunks = int((length($locked) - 307) / 65552) + 1;
    cmp_ok($chunks, '>=', 3, "the locked file has $chunks chunks");
    my %done = (
        'a bit changed in the first chunk'  => [ 0, sub { substr($_[0], 307 + 500, 1) ^= "\1" } ],
        'a bit changed in the second chunk' => [ 1, sub { substr($_[0], 307 + 65552 + 500, 1) ^= "\x80" } ],
        'a bit changed in the last byte'    => [ $chunks - 1, sub { substr($_[0], -1, 1) ^= "\1" } ],
        'cut where the first chunk ends'    => [ 1, sub { $_[0] = substr $_[0], 0, 307 + 65552 } ],
        'cut to its header'                 => [ 0, sub { $_[0] = substr $_[0], 0, 307 } ],
        'a byte added'                      => [ $chunks - 1, sub { $_[0] .= "\0" } ],
    );
    for my $what (sort keys %done) {
        my ($chunk, $change) = @{ $done{$what} };
        my $bytes = $locked;
        $change->($bytes);
        put("$dir/damaged", $bytes);
        is(ended(sub { Picture::Lock->verify(from => "$dir/damaged", @secret) }), "damaged at chunk $chunk", "$what: verify says damaged at chunk $chunk");
        is(ended(sub { Picture::Lock->unlock(from => "$dir/damaged", to => "$dir/out", @secret) }), "damaged at chunk $chunk", 'and so does unlock');
        is(ended(sub { Picture::Lock->list(from => "$dir/damaged", @secret) }), "damaged at chunk $chunk", 'and list, which gives no list');
    }
    is(names($dir), 'damaged', 'not one of those unlocks left anything: no directory, and no partial one');

    my $bytes = $locked;
    substr($bytes, 40, 1) ^= "\1";
    put("$dir/damaged", $bytes);
    is(ended(sub { Picture::Lock->verify(from => "$dir/damaged", @secret) }), 'damaged data', 'a bit changed in the header is damage, and no chunk is named');
    is(ended(sub { Picture::Lock->unlock(from => "$dir/damaged", to => "$dir/out", @secret) }), 'damaged data', 'to unlock as to verify');
    put("$dir/damaged", 'not a locked file at all, only some text that is long enough to be asked');
    is(ended(sub { Picture::Lock->verify(from => "$dir/damaged", @secret) }), 'not made by Picture::Lock', 'a file of something else is not made by Picture::Lock');
    is(ended(sub { Picture::Lock->info("$dir/damaged") }), 'not made by Picture::Lock', 'and info says so too');
    like(ended(sub { Picture::Lock->info("$dir/none") }), qr/\Acannot read .*none: /, 'a file that is not there cannot be read');
    like(ended(sub { Picture::Lock->verify(from => $dir, @secret) }), qr/\Acannot read .*: /, 'nor can a directory');
    like(ended(sub { Picture::Lock->unlock(from => "$dir/none", to => "$dir/out", @secret) }), qr/\Acannot read none: /, 'and unlock names what it could not read');
    is(names($dir), 'damaged', 'still nothing was made');
}

# ---- what cannot be kept, and what changes ------------------------------------- #

SKIP: {
    my $bad = tree();
    my $dir = fresh();
    skip 'no named pipes here', 3 unless eval { POSIX::mkfifo("$bad/sub/pipe", 0600) } && -p "$bad/sub/pipe";
    my $kept = seen($bad);
    is(ended(sub { Picture::Lock->lock(directory => $bad, to => "$dir/out", @secret) }),
        'the directory holds what cannot be kept: pipe sub/pipe', 'a directory with a pipe in it is not locked, and the pipe is named');
    is(names($dir), '', 'nothing was written');
    is_deeply(seen($bad), $kept, 'and the directory is as it was');
}

{
    my $moving = tree();
    my $dir    = fresh();
    Picture::Lock::_container_hook(at => 3, how => 'append', file => "$moving/sub/big");
    is(ended(sub { Picture::Lock->lock(directory => $moving, to => "$dir/out", @secret) }),
        'a file changed while it was being read: sub/big', 'a file that grows while it is read fails the lock, and is named');
    Picture::Lock::_container_steps();
    is(names($dir), '', 'nothing is left of the file that was being written');
    is(-s "$moving/sub/big", 150_001, 'the byte was added by the test, as the first chunk was written');

    {
        (my $said = ended(sub { Picture::Lock->lock(directory => "$dir/none", to => "$dir/out", @secret) })) =~ s/: .*//;
        is($said, 'cannot read none', 'a directory that is not there cannot be locked');
    }
    put("$dir/afile", 'x');
    like(ended(sub { Picture::Lock->lock(directory => "$dir/afile", to => "$dir/out", @secret) }), qr/\Acannot read afile: /, 'nor can a file');
    is(names($dir), 'afile', 'and nothing was made for either');
}

SKIP: {
    my $twice = tree();
    my $dir   = fresh();
    skip 'no second name for a file on this disk', 2 unless eval { link "$twice/sub/text", "$twice/sub/twin" };
    my $done = Picture::Lock->lock(directory => $twice, to => "$dir/out", @secret);
    is_deeply($done->{told}, [ [ 'many names', 'sub/text' ], [ 'many names', 'sub/twin' ] ],
        'a file with two names is locked as two files, and each name is told of, once');
    is($done->{records}, 11, 'both are among what was locked');
}

# ---- the file that is written, inside the directory ---------------------------- #

{
    my $self = tree();
    my $kept = seen($self);
    my $done = Picture::Lock->lock(directory => $self, to => "$self/self.piclock", @secret);
    is_deeply($done->{told}, [ [ 'left out', 'self.piclock.partial' ] ], 'a directory can be locked into a file inside itself, which is left out and told of');
    is($done->{records}, 10, 'the ten entries are locked and the file is not one of them');
    my $out = fresh();
    Picture::Lock->unlock(from => "$self/self.piclock", to => "$out/back", @secret);
    is(join(' ', sort keys %{ seen("$out/back") }), join(' ', sort keys %$kept), 'what comes back has every name the directory had, and not the locked file');
}

# ---- every step, failing ------------------------------------------------------- #

{
    my $source = tree();
    my $kept   = seen($source);
    my $dir    = fresh();
    Picture::Lock::_container_hook(how => 'count');
    Picture::Lock->lock(directory => $source, to => "$dir/counted", @secret);
    my @steps = Picture::Lock::_container_steps();
    is(join(' ', $steps[0], $steps[1], @steps[ -3 .. -1 ]), 'make write sync check publish',
        'a lock makes its file, writes, flushes, reads it back and gives it its name: ' . @steps . ' steps for this tree');
    is(scalar(grep { $_ eq 'write' } @steps), @steps - 4, 'and every step between is a write');

    my (@left, @said, @hurt);
    for my $at (1 .. @steps) {
        Picture::Lock::_container_hook(at => $at, how => 'fail');
        my $said = ended(sub { Picture::Lock->lock(directory => $source, to => "$dir/out", @secret) });
        Picture::Lock::_container_steps();
        push @said, "$at $steps[$at - 1]: $said" unless $said =~ /\Acannot (?:write out\.partial|make out): No space left on device\z/;
        push @left, "$at $steps[$at - 1]: " . names($dir) unless names($dir) eq 'counted';
        push @hurt, $at unless flat(seen($source)) eq flat($kept);
    }
    is_deeply(\@said, [], 'a lock whose every step fails in turn says which file could not be written, and why');
    is_deeply(\@left, [], 'leaves no file and no partial file, at any step');
    is_deeply(\@hurt, [], 'and the directory is as it was after every one');
    is(ended(sub { Picture::Lock->lock(directory => $source, to => "$dir/out", @secret) }), 'done', 'with no step failing it is locked');

    my $sealed = slurp("$dir/out");
    Picture::Lock::_container_hook(how => 'count');
    Picture::Lock->unlock(from => "$dir/out", to => "$dir/first", @secret);
    @steps = Picture::Lock::_container_steps();
    is(join(' ', $steps[0], $steps[1], $steps[-1]), 'make piece publish', 'an unlock makes its directory, fills it piece by piece and gives it its name: ' . @steps . ' steps');
    (@left, @said) = ();
    for my $at (1 .. @steps) {
        Picture::Lock::_container_hook(at => $at, how => 'fail');
        my $said = ended(sub { Picture::Lock->unlock(from => "$dir/out", to => "$dir/back", @secret) });
        Picture::Lock::_container_steps();
        push @said, "$at $steps[$at - 1]: $said" unless $said =~ /\Acannot (?:write back\.partial|make back): No space left on device\z/;
        push @left, "$at $steps[$at - 1]: " . names($dir) unless names($dir) eq 'counted first out';
    }
    is_deeply(\@said, [], 'an unlock whose every step fails in turn says so');
    is_deeply(\@left, [], 'and leaves no directory and no partial one, with all that was in it taken away');
    ok(slurp("$dir/out") eq $sealed, 'the locked file is as it was after all of them');
}

# ---- the process ended, at every step ------------------------------------------ #

# A child is ended by the system at one step, and the disk is looked at.
sub ended_at {
    my ($at, $code) = @_;
    my $child = fork // die "cannot fork: $!";
    if (!$child) {
        Picture::Lock::_container_hook(at => $at, how => 'kill');
        eval { $code->() };
        POSIX::_exit(0);
    }
    waitpid $child, 0;
    return ($? & 127) == 9 ? 'killed' : $? == 0 ? 'finished' : "left with $?";
}

{
    my $source = tree();
    my $kept   = seen($source);
    my $dir    = fresh();
    my (@wrong, %state, $killed);
    for my $at (1 .. 40) {
        my $how = ended_at($at, sub { Picture::Lock->lock(directory => $source, to => "$dir/out", @secret) });
        last if $how eq 'finished';
        $killed++;
        my $left  = names($dir);
        my $whole = $left =~ /\bout\b(?!\.)/ ? ended(sub { Picture::Lock->verify(from => "$dir/out", @secret) }) : 'no file';
        $state{"$left / $whole"}++;
        push @wrong, "$at: $how, left '$left', the file: $whole"
            unless $how eq 'killed' && ($left eq '' || $left eq 'out.partial' && $whole eq 'no file' || $left =~ /\Aout(?: out\.partial)?\z/ && $whole eq 'done');
        push @wrong, "$at: the directory was changed" unless flat(seen($source)) eq flat($kept);
        if (-e "$dir/out.partial" && !-e "$dir/out") {
            my $next = ended(sub { Picture::Lock->lock(directory => $source, to => "$dir/out", @secret) });
            push @wrong, "$at: the next run said '$next'" unless $next =~ /\Aout$PARTIAL/;
        }
        unlink "$dir/out", "$dir/out.partial";
    }
    cmp_ok($killed // 0, '>=', 6, 'a lock was ended by the system at each of its ' . ($killed // 0) . ' steps');
    is_deeply(\@wrong, [], 'what is left is nothing, or a partial file, or the whole file: and the next run names a partial file and stops')
        or diag(join "\n", map { "$state{$_} x $_" } sort keys %state);
    ok($state{' / no file'} && $state{'out.partial / no file'}, 'both nothing and a partial file were seen') or diag(join ', ', sort keys %state);

    # The last child was not ended, and locked the directory.
    unlink "$dir/out";
    Picture::Lock->lock(directory => $source, to => "$dir/out", @secret);
    my $sealed = slurp("$dir/out");
    Picture::Lock::_container_hook(how => 'count');
    Picture::Lock->unlock(from => "$dir/out", to => "$dir/counted", @secret);
    my $last = () = Picture::Lock::_container_steps();
    my $mode = (stat $source)[2] & 07777;
    system 'rm', '-rf', "$dir/counted";
    (@wrong, %state) = ();
    $killed = 0;
    for my $at (1 .. 40) {
        my $how = ended_at($at, sub { Picture::Lock->unlock(from => "$dir/out", to => "$dir/back", @secret) });
        last if $how eq 'finished';
        $killed++;
        my $left = names($dir);
        $state{$left}++;
        push @wrong, "$at: $how, left '$left'" unless $how eq 'killed' && $left =~ /\A(?:back\.partial )?out\z/;
        # Its owner's alone while it is filled. When it is whole, and has
        # only its name to come, it has the mode that was locked.
        push @wrong, sprintf('%d: the partial directory has mode %04o', $at, (stat "$dir/back.partial")[2] & 07777)
            if -e "$dir/back.partial" && ((stat "$dir/back.partial")[2] & 07777) != ($at < $last ? 0700 : $mode);
        if (-e "$dir/back.partial") {
            my $next = ended(sub { Picture::Lock->unlock(from => "$dir/out", to => "$dir/back", @secret) });
            push @wrong, "$at: the next run said '$next'" unless $next =~ /\Aback$PARTIAL/;
            system 'rm', '-rf', "$dir/back.partial";
        }
    }
    cmp_ok($killed, '>=', 3, "an unlock was ended by the system at each of its $killed steps");
    is_deeply(\@wrong, [], 'what is left is nothing or a partial directory, never a directory by the name asked for: and the next run names it and stops')
        or diag(join ', ', map { "$state{$_} x '$_'" } sort keys %state);
    ok(slurp("$dir/out") eq $sealed, 'the locked file is as it was');
    system 'rm', '-rf', "$dir/back";
    is(ended(sub { Picture::Lock->unlock(from => "$dir/out", to => "$dir/back", @secret) }), 'done', 'and still unlocks');
    is_deeply(seen("$dir/back"), $kept, 'to what was locked');
}

# ---- taking the source away ----------------------------------------------------- #

{
    my $source = tree();
    my $kept   = seen($source);
    my $dir    = fresh();
    put("$dir/outside", 'not in the directory');
    symlink "$dir/outside", "$source/sub/away" or die $!;
    chmod 0555, "$source/sub/deep";
    $kept = seen($source);

    # The file fails its reading back: nothing is removed.
    Picture::Lock::_container_hook(at => 0, how => 'count');
    Picture::Lock->lock(directory => $source, to => "$dir/count", @secret);
    my @steps = Picture::Lock::_container_steps();
    my ($check) = grep { $steps[$_ - 1] eq 'check' } 1 .. @steps;
    Picture::Lock::_container_hook(at => $check, how => 'corrupt', file => "$dir/out.partial");
    my $said = ended(sub { Picture::Lock->lock(directory => $source, to => "$dir/out", @secret, remove => 1) });
    Picture::Lock::_container_steps();
    is($said, 'what was written did not read back as what was sealed (damaged data)',
        'a file that a test changes after it was written does not read back, and the lock fails');
    is(names($dir), 'count outside', 'no file is left');
    is_deeply(seen($source), $kept, 'and though the source was to be taken away, not a thing in it is touched');

    # It reads back: everything that was locked is removed.
    my $done = Picture::Lock->lock(directory => $source, to => "$dir/out", @secret, remove => 1);
    is(join(' ', map { "$_ $done->{$_}" } 'records', 'removed', 'kept'), 'records 11 removed 11 kept 0', 'with remove, the eleven entries that were locked are removed');
    ok(!-e $source, 'and the directory itself is gone');
    is(slurp("$dir/outside"), 'not in the directory', 'a file that a link in it led to is not touched');
    Picture::Lock->unlock(from => "$dir/out", to => "$dir/back", @secret);
    is_deeply(seen("$dir/back"), $kept, 'what was removed is all in the locked file');
}

{
    # A file changed after it was read, and a file added: both are left.
    my $source = tree();
    my $dir    = fresh();
    Picture::Lock::_container_hook(how => 'count');
    Picture::Lock->lock(directory => $source, to => "$dir/count", @secret);
    my @steps = Picture::Lock::_container_steps();
    my ($check) = grep { $steps[$_ - 1] eq 'check' } 1 .. @steps;

    Picture::Lock::_container_hook(at => $check, how => 'append', file => "$source/sub/text");
    my $done = Picture::Lock->lock(directory => $source, to => "$dir/changed", @secret, remove => 1);
    Picture::Lock::_container_steps();
    is_deeply([ sort map { "$_->[0]: $_->[1]" } @{ $done->{told} } ],
        [ 'kept, not empty: ', 'kept, not empty: sub', 'kept, not what was locked: sub/text' ],
        'a file that was changed after it was locked is left, with the directories it is in, and each is told of');
    is(join(' ', map { "$_ $done->{$_}" } 'removed', 'kept'), 'removed 7 kept 3', 'the seven other entries are removed');
    is(join(' ', sort keys %{ seen($source) }), 'sub sub/text', 'and only that file and its directory are left');
    like(slurp("$source/sub/text"), qr/line 3000 of some text\n!\z/, 'with the byte that was added to it');

    # A byte changed in place: the same length, and only the bytes say so.
    my $inplace = tree();
    Picture::Lock::_container_hook(at => $check, how => 'corrupt', file => "$inplace/sub/text");
    $done = Picture::Lock->lock(directory => $inplace, to => "$dir/inplace", @secret, remove => 1);
    Picture::Lock::_container_steps();
    is_deeply([ sort map { "$_->[0]: $_->[1]" } @{ $done->{told} } ],
        [ 'kept, not empty: ', 'kept, not empty: sub', 'kept, not what was locked: sub/text' ],
        'a file with one byte changed, and the length it had, is left: a file is held against the locked file byte for byte');
    is(-s "$inplace/sub/text", length join('', map { "line $_ of some text\n" } 1 .. 3000), 'it is as long as it was');

    my $again = tree();
    Picture::Lock::_container_hook(at => $check, how => 'append', file => "$again/sub/deep/new");
    $done = Picture::Lock->lock(directory => $again, to => "$dir/added", @secret, remove => 1);
    Picture::Lock::_container_steps();
    is_deeply([ sort map { "$_->[0]: $_->[1]" } @{ $done->{told} } ], [ 'kept, not empty: ', 'kept, not empty: sub', 'kept, not empty: sub/deep' ],
        'a file that was added after the directory was locked is not in the locked file, so it is left, and its directories with it');
    is(join(' ', sort keys %{ seen($again) }), 'sub sub/deep sub/deep/new', 'it is all that is left');
    is(sprintf('%04o', (stat "$again/sub/deep")[2] & 07777), '0750', 'and a directory that was left has the mode it had');
}

# ---- another key for the same file ---------------------------------------------- #

{
    my $source = tree();
    my $kept   = seen($source);
    my $dir    = fresh();
    my $out    = "$dir/out";
    Picture::Lock->lock(directory => $source, to => $out, @secret);
    my $first = slurp($out);
    my @new   = (@pic, clicks => $others);

    is(ended(sub { Picture::Lock->rekey(file => $out, @pic, clicks => $others, new_clicks => $clicks) }), 'cannot unlock', 'a rekey with the wrong old clicks cannot unlock');
    ok(slurp($out) eq $first, 'and the file is not touched');
    is(Picture::Lock->rekey(file => $out, @secret, new_clicks => $others), 1, 'a rekey with the right ones is made');
    my $second = slurp($out);
    ok(substr($second, 307) eq substr($first, 307), 'not a byte after the header is changed');
    ok(substr($second, 0, 307) ne substr($first, 0, 307) && substr($second, 176, 19) eq substr($first, 176, 19), 'the header is another, with the same prefix');
    is(ended(sub { Picture::Lock->verify(from => $out, @secret) }), 'cannot unlock', 'the old clicks no longer open it');
    is(ended(sub { Picture::Lock->unlock(from => $out, to => "$dir/back", @new) }), 'done', 'the new ones do');
    is_deeply(seen("$dir/back"), $kept, 'and what is in it is what was locked');
    is(names($dir), 'back out', 'no header is left beside the file');

    is(Picture::Lock->rekey(file => $out, @new, new_image_bytes => 'a new picture', new_width => 800, new_height => 600,
        new_clicks => [ [ 10, 10 ], [ 200, 100 ], [ 400, 300 ], [ 600, 500 ], [ 790, 590 ] ], new_passphrase => 'and a passphrase', radius => 4), 1,
        'another picture, other clicks, a passphrase and a radius can all be given at once');
    is(join(' ', map { Picture::Lock->info($out)->{$_} } 'radius', 'passphrase'), '4 1', 'the header says the new radius, and that a passphrase is expected');
    is(ended(sub { Picture::Lock->verify(from => $out, image_bytes => 'a new picture', width => 800, height => 600,
        clicks => [ [ 10, 10 ], [ 200, 100 ], [ 400, 300 ], [ 600, 500 ], [ 790, 590 ] ], passphrase => 'and a passphrase') }), 'done', 'and they open it');

    # Each step of a rekey failing, and then the process ended at each.
    Picture::Lock->lock(directory => $source, to => "$dir/two", @secret);
    Picture::Lock::_container_hook(how => 'count');
    Picture::Lock->rekey(file => "$dir/two", @secret, new_clicks => $others);
    my @steps = Picture::Lock::_container_steps();
    is("@steps", 'write backup header done', 'a rekey keeps the old header beside the file, gives the copy its name, writes the new header and removes the copy');
    Picture::Lock->rekey(file => "$dir/two", @new, new_clicks => $clicks);

    my $opens = sub {
        my $old = ended(sub { Picture::Lock->verify(from => "$dir/two", @secret) }) eq 'done';
        my $now = ended(sub { Picture::Lock->verify(from => "$dir/two", @new) }) eq 'done';
        return $old && !$now ? 'old' : $now && !$old ? 'new' : 'NEITHER OR BOTH';
    };
    my @after;
    for my $how ('fail', 'kill') {
        for my $at (1 .. 4) {
            if ($how eq 'fail') {
                Picture::Lock::_container_hook(at => $at, how => 'fail');
                ended(sub { Picture::Lock->rekey(file => "$dir/two", @secret, new_clicks => $others) });
                Picture::Lock::_container_steps();
            }
            else {
                ended_at($at, sub { Picture::Lock->rekey(file => "$dir/two", @secret, new_clicks => $others) });
            }
            my $state = join ' ', "$how at $steps[$at - 1]:", $opens->(), (-e "$dir/two.header-backup" ? 'backup' : 'no backup');
            my $next  = ended(sub { Picture::Lock->rekey(file => "$dir/two", @secret, new_clicks => $others) });
            (my $first = $next) =~ s/,.*//;
            push @after, "$state, then '$first' and " . $opens->();
            # Back to the old clicks for the next round, whatever happened.
            ended(sub { Picture::Lock->rekey(file => "$dir/two", @new, new_clicks => $clicks) }) if $opens->() eq 'new';
            unlink "$dir/two.header-backup.partial";
        }
    }
    is_deeply(\@after, [
        "fail at write: old no backup, then 'done' and new",
        "fail at backup: old no backup, then 'done' and new",
        "fail at header: old backup, then 'a rekey that did not finish was undone' and old",
        "fail at done: new backup, then 'a rekey that did not finish was undone' and old",
        "kill at write: old no backup, then 'done' and new",
        "kill at backup: old no backup, then 'done' and new",
        "kill at header: old backup, then 'a rekey that did not finish was undone' and old",
        "kill at done: new backup, then 'a rekey that did not finish was undone' and old",
    ], 'a rekey that fails or is ended at any step leaves a file that one of the two secrets opens, and the next rekey undoes what was begun');
    is($opens->(), 'old', 'at the end of all that the file opens as it did at the start');
    is(ended(sub { Picture::Lock->unlock(from => "$dir/two", to => "$dir/whole", @secret) }), 'done', 'and unlocks');
    is_deeply(seen("$dir/whole"), $kept, 'to what was locked');

    # A file whose first chunk is damaged is not given a new header.
    {
        my $hurt = slurp("$dir/two");
        substr($hurt, 307 + 1000, 1) ^= "\1";
        put("$dir/hurt", $hurt);
        is(ended(sub { Picture::Lock->rekey(file => "$dir/hurt", @secret, new_clicks => $others) }),
            'what was written did not read back as what was sealed (damaged data)',
            'a rekey holds its new header against the first chunk of the file, and is not made if that does not open');
        ok(slurp("$dir/hurt") eq $hurt && !-e "$dir/hurt.header-backup", 'the file is not touched, and nothing is left beside it');
    }

    # A header beside the file that is not this file's.
    put("$dir/two.header-backup", substr $first, 0, 307);
    is(ended(sub { Picture::Lock->rekey(file => "$dir/two", @secret, new_clicks => $others) }), 'the header kept beside the file is not a header of this file',
        'the header of another file, left beside this one, is not written over it');
    put("$dir/two.header-backup", 'not a header');
    is(ended(sub { Picture::Lock->rekey(file => "$dir/two", @secret, new_clicks => $others) }), 'the header kept beside the file is not a header of this file',
        'nor is something that is not a header');
    is($opens->(), 'old', 'and the file opens as it did');
}

# ---- a file that version 1 made, kept --------------------------------------------- #

{
    # t/data/locked-v1.piclock is written by tools/make-container.pl with
    # nothing drawn. Every later version must still unlock it.
    my $kept = 't/data/locked-v1.piclock';
    my $dir  = fresh();
    is(-s $kept, 547, 'the locked file that ships is 547 bytes');
    my $info = Picture::Lock->info($kept);
    is(join(' ', map { "$_ $info->{$_}" } 'version', 'memory', 'passes', 'lanes', 'radius', 'clicks', 'passphrase', 'chunks'),
        'version 1 memory 8192 passes 1 lanes 1 radius 13 clicks 5 passphrase 0 chunks 1', 'its header says what it was made with');
    is(ended(sub { Picture::Lock->unlock(from => $kept, to => "$dir/back", @secret) }), 'done', 'it unlocks with the picture and the clicks it was made with');
    is_deeply(seen("$dir/back"), {
        'hello.txt' => 'file 0644 at 1700000001 of 6: ' . unpack('H*', Crypt::Symmetric::Primitives::blake2b("hello\n", 16)),
        'sub'       => 'directory 0700 at 1700000002',
        'sub/up'    => 'link to ../hello.txt',
        'sub/zeros' => 'file 0400 at 1700000004 of 5000: ' . unpack('H*', Crypt::Symmetric::Primitives::blake2b("\0" x 5000, 16)),
    }, 'to the tree it was made from: every name, mode, time and byte, and its link');
    is(join(' ', sprintf('%04o', (stat "$dir/back")[2] & 07777), (stat "$dir/back")[9]), '0755 1700000000', 'in a directory with the mode and the time that were locked');
    is(ended(sub { Picture::Lock->verify(from => $kept, @pic, clicks => $others) }), 'cannot unlock', 'and not with other clicks');
}

# ---- what the doors will not take ------------------------------------------------ #

{
    my $dir = fresh();
    my @wrong = (
        [ 'no directory',             sub { Picture::Lock->lock(to => "$dir/x", @secret) },                              qr/\Alock needs directory and to/ ],
        [ 'no clicks',                sub { Picture::Lock->lock(directory => $tree, to => "$dir/x", @pic) },              qr/\Alock needs clicks/ ],
        [ 'no picture',               sub { Picture::Lock->lock(directory => $tree, to => "$dir/x", clicks => $clicks) }, qr/\Alock takes one of image, image_bytes and image_hash/ ],
        [ 'two clicks',               sub { Picture::Lock->lock(directory => $tree, to => "$dir/x", @pic, clicks => [ [ 1, 1 ], [ 2, 2 ] ]) }, qr/\Aa picture takes 4 to 16 clicks/ ],
        [ 'less memory than a file may ask', sub { Picture::Lock->lock(directory => $tree, to => "$dir/x", @secret, memory => 4096) }, qr/\Alock: a locked file may ask for 8192 to/ ],
        [ 'a radius off the ladder',  sub { Picture::Lock->lock(directory => $tree, to => "$dir/x", @secret, radius => 12) }, qr/\Alock: the radius is one of/ ],
        [ 'a zero byte in a path',    sub { Picture::Lock->lock(directory => $tree, to => "$dir/x\0y", @secret) },        qr/\Alock: a path may not hold a zero byte/ ],
        [ 'a name it does not know',  sub { Picture::Lock->lock(directory => $tree, to => "$dir/x", @secret, erase => 1) }, qr/\Alock does not know 'erase'/ ],
        [ 'a to for verify',          sub { Picture::Lock->verify(from => $file, to => "$dir/x", @secret) },              qr/\Averify takes no to/ ],
        [ 'no to for a directory',    sub { Picture::Lock->unlock(from => $file, @secret) },                              qr/\Aunlock needs to: what is locked is a directory, and only bytes are handed back/ ],
        [ 'no file to open',          sub { Picture::Lock->unlock(to => "$dir/x", @secret) },                             qr/\Aunlock takes one of from and locked/ ],
        [ 'a file given twice',       sub { Picture::Lock->verify(from => $file, locked => 'bytes', @secret) },           qr/\Averify takes one of from and locked/ ],
        [ 'a to for list',            sub { Picture::Lock->list(from => $file, to => "$dir/x", @secret) },                qr/\Alist takes no to/ ],
        [ 'no file for rekey',        sub { Picture::Lock->rekey(@secret, new_clicks => $others) },                        qr/\Arekey needs file/ ],
        [ 'a new size and no new picture', sub { Picture::Lock->rekey(file => $file, @secret, new_width => 9, new_height => 9) }, qr/\Arekey: new_width and new_height go with a new picture/ ],
    );
    for my $case (@wrong) {
        my ($what, $code, $message) = @$case;
        ok(!eval { $code->(); 1 } && $@ =~ $message, "refused: $what") or diag($@);
    }
    is(names($dir), '', 'and nothing was made for any of them');
}

done_testing;
