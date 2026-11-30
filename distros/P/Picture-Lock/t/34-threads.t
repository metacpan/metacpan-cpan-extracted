#!perl
use 5.010;
use strict;
use warnings;
use Config;

# threads is loaded before Test::More where there are threads at all, and
# nothing is tested inside a thread: each hands its account back, and the
# checks are made here.
BEGIN {
    if ($Config{useithreads}) {
        require threads;
        threads->import;
    }
}

use Test::More;
use Picture::Lock;

# Four threads at once, each locking bytes, unlocking them, being refused for
# a wrong click, storing a password and validating it, and packing and
# unpacking, a dozen times over. Every call must answer as it does alone, and
# what is worked out from the same things must be the same bytes in every
# thread. The costs are the least there are: four tries at once hold four
# times 8 MiB.

plan skip_all => 'this perl has no threads' unless $Config{useithreads};

my $THREADS = 4;
my $ROUNDS  = 12;

my $png   = "\x89PNG\r\n\x1a\n" . pack('N a4 N N', 13, 'IHDR', 1920, 1080) . 'a picture for four threads';
my $five  = [ [ 412, 96 ], [ 1310, 540 ], [ 88, 901 ], [ 960, 333 ], [ 1702, 77 ] ];
my $wrong = [ [ 412, 96 ], [ 1310, 540 ], [ 88, 901 ], [ 960, 333 ], [ 1500, 700 ] ];
my @cost  = (memory => 8192, passes => 1);
my %seed  = (salt => pack('C*', 0x00 .. 0x0f), nonce => pack('C*', 0x10 .. 0x27),
    prefix => pack('C*', 0x30 .. 0x42), master => pack('C*', 0x80 .. 0x9f));

# A header from parts that are all given: the same bytes wherever it is made.
sub header {
    my $hash = { Picture::Lock::picture(image_bytes => $png) }->{image_hash};
    return Picture::Lock::_header_build(image_hash => $hash, clicks => $five, radius => 13,
        width => 1920, height => 1080, lanes => 1, @cost, %seed);
}

# One thread's work. What it gives back is how many rounds held, the first
# few things that did not, and the header it built.
sub work {
    my ($id) = @_;
    my ($held, @said) = (0);
    for my $round (1 .. $ROUNDS) {
        my $bytes = "thread $id, round $round: " . join '', map { chr(($id * 31 + $round * 7 + $_) % 251) } 0 .. 4999;
        my @parts;
        my $locked = eval { Picture::Lock->lock(data => $bytes, image_bytes => $png, clicks => $five, @cost) };
        push @parts, 'lock: ' . ($@ || 'gave nothing') unless defined $locked;
        if (defined $locked) {
            my $back = eval { Picture::Lock->unlock(locked => $locked, image_bytes => $png, clicks => $five) };
            push @parts, 'unlock: ' . ($@ || 'other bytes') unless defined $back && $back eq $bytes;
            my $opened = eval { Picture::Lock->unlock(locked => $locked, image_bytes => $png, clicks => $wrong); 1 };
            push @parts, 'a wrong click: ' . ($opened ? 'it opened' : $@) unless !$opened && $@ =~ /\Acannot unlock/;
        }
        my $stored = eval { Picture::Lock::generate_password(image_bytes => $png, clicks => $five, memory => 1024, passes => 1) };
        push @parts, 'generate_password: ' . ($@ || 'gave nothing') unless defined $stored;
        if (defined $stored) {
            push @parts, 'validate_password refused the clicks it was made from'
                unless Picture::Lock::validate_password($stored, image_bytes => $png, clicks => $five);
            push @parts, 'validate_password took a wrong click'
                if Picture::Lock::validate_password($stored, image_bytes => $png, clicks => $wrong);
        }
        my $packed = eval { Picture::Lock::compress($bytes) };
        push @parts, 'compress and decompress: ' . ($@ || 'other bytes')
            unless defined $packed && eval { Picture::Lock::decompress($packed, length $bytes) } eq $bytes;
        $held++ unless @parts;
        push @said, map { "thread $id, round $round, $_" } @parts if @said < 5;
    }
    return ($held, join("\n", @said), header());
}

my $alone = header();
is(length $alone, 307, 'a header is built here, before any thread is started');

my @threads = map { threads->create({ context => 'list' }, \&work, $_) } 1 .. $THREADS;
my @back    = map { [ $_->join ] } @threads;

is(scalar(grep { @$_ == 3 } @back), $THREADS, "$THREADS threads ran to their end and each handed back its account");
is_deeply([ map { $_->[0] } @back ], [ ($ROUNDS) x $THREADS ],
    "in each, all $ROUNDS rounds held: bytes locked and unlocked, a wrong click refused, a password stored and validated, bytes packed and unpacked")
    or diag(join "\n", grep { length } map { $_->[1] // '' } @back);
is_deeply([ map { $_->[2] } @back ], [ ($alone) x $THREADS ], 'and a header built from the same parts is the same 307 bytes in every thread');

is(Picture::Lock->unlock(locked => Picture::Lock->lock(data => 'after', image_bytes => $png, clicks => $five, @cost),
    image_bytes => $png, clicks => $five), 'after', 'with the threads gone, this one locks and unlocks as before');

done_testing;
