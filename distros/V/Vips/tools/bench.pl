#!/usr/bin/perl
# Micro-benchmarks of the binding's hot paths.
#
#   perl -Mblib tools/bench.pl                     # print results
#   perl -Mblib tools/bench.pl --save base.tsv     # save as the reference
#   perl -Mblib tools/bench.pl --compare base.tsv  # compare with a reference
#   perl -Mblib tools/bench.pl --only call         # scenarios matching a regexp
#
# Noise control: libvips runs single-threaded (--threads, default 1); the
# scenarios are interleaved over --rounds rounds (default 15) of --time
# seconds each (default 0.1), so a burst of load on the machine hits all of
# them alike; the median time per iteration over the rounds is reported.
# In --compare mode a scenario slower than the reference by more than
# --threshold percent (default 3) is marked SLOWER and the exit code is 1.
# Check the noise of a machine by comparing a build with its own reference.
use strict;
use warnings;
use FindBin qw($Bin);
use Getopt::Long;
use File::Temp ();
use Time::HiRes qw(time);

use Vips::Image;
use Vips::Const qw(:format);

my %opt = (time => 0.1, rounds => 15, threshold => 3, threads => 1);
GetOptions(\%opt, 'save=s', 'compare=s', 'only=s', 'time=f', 'rounds=i', 'threshold=f', 'threads=i')
    or die "usage: $0 [--save FILE] [--compare FILE] [--only REGEXP]\n";
Vips::concurrency_set($opt{threads});

# The call syntax of operations changed from arrayrefs to flat arguments;
# the benchmark works with both so results stay comparable across it.
my $FLAT = eval { Vips::Image->black(2, 2); 1 } ? 1 : 0;
sub op {
    my ($invocant, $name, @args) = @_;
    # old style: the scenarios below pass required arguments only
    return $FLAT ? $invocant->$name(@args) : $invocant->$name(\@args);
}

my $jpg = do {
    my $file = "$Bin/../t/data/input.jpg";
    open my $f, '<:raw', $file or die "$file: $!";
    local $/;
    <$f>;
};
# file_jpeg_avg reads a copy in a temporary directory: the speed of the
# file system the checkout lives on (e.g. a container overlay) would
# otherwise dominate and differ between builds.
my $tmpdir = File::Temp->newdir;
my $jpg_file = "$tmpdir/input.jpg";
{ open my $f, '>:raw', $jpg_file or die "$jpg_file: $!"; print {$f} $jpg; close $f or die; }

my $img   = $FLAT ? Vips::Image->black(8, 8) : Vips::Image->black([8, 8]);
my $xyz   = $FLAT ? Vips::Image->xyz(16, 16) : Vips::Image->xyz([16, 16]);
my $small = op($xyz, 'cast', VIPS_FORMAT_UCHAR)->copy_memory;
my $raw1m = "\x80" x (1024 * 1024);

my @scenarios = (
    [ 'call_cached'       => sub { Vips::Operation->call('linear', [$img, 1, 2]) } ],
    [ 'call_nocache'      => sub { Vips::Operation->call('linear', [$img, 1, 2]) }, 'nocache' ],
    [ 'method_cached'     => sub { op($img, 'linear', 1, 2) } ],
    [ 'method_two_images' => sub { op($img, 'add', $img) } ],
    [ 'method_class'      => sub { op('Vips::Image', 'black', 4, 4) } ],
    [ 'overload_add'      => sub { $img + 1 } ],
    [ 'overload_img_img'  => sub { $img * $img } ],
    [ 'property_width'    => sub { $img->width } ],
    [ 'getpoint'          => sub { op($xyz, 'getpoint', 3, 3) } ],
    [ 'memory_small'      => sub { Vips::Image->new_from_memory("\0", 1, 1, 1, VIPS_FORMAT_UCHAR) } ],
    [ 'memory_1mb'        => sub { Vips::Image->new_from_memory($raw1m, 1024, 1024, 1, VIPS_FORMAT_UCHAR) } ],
    [ 'file_jpeg_avg'     => sub { Vips::Image->new_from_file($jpg_file)->avg }, 'nocache' ],
    [ 'buffer_jpeg_avg'   => sub { Vips::Image->new_from_buffer($jpg, '')->avg }, 'nocache' ],
    [ 'write_png_buffer'  => sub { $small->write_to_buffer('.png') }, 'nocache' ],
    [ 'source_callbacks'  => sub {
            my $pos = 0;
            my $s = Vips::Source->new_from_callbacks(read => sub {
                my $c = substr($jpg, $pos, $_[0]); $pos += length $c; $c });
            Vips::Image->new_from_source($s, '')->avg;
        }, 'nocache' ],
    [ 'target_callbacks'  => sub {
            my $out = '';
            $small->write_to_target(
                Vips::Target->new_to_callbacks(write => sub { $out .= $_[0]; length $_[0] }), '.png');
        }, 'nocache' ],
    [ 'error_catch'       => sub { eval { op($img, 'extract_area', 0, 0, 100, 100) } } ],
);

my $default_cache = Vips::cache_get_max();
my @selected = grep { !$opt{only} || $_->[0] =~ /$opt{only}/ } @scenarios;

sub with_cache_mode {
    my ($mode, $code) = @_;
    Vips::cache_set_max(($mode // '') eq 'nocache' ? 0 : $default_cache);
    $code->();
}

# warm up: introspection, AUTOLOAD, caches
for my $s (@selected) {
    my (undef, $code, $mode) = @$s;
    with_cache_mode($mode, sub { $code->() for 1 .. 3 });
}

my %samples;
for my $round (1 .. $opt{rounds}) {
    for my $s (@selected) {
        my ($name, $code, $mode) = @$s;
        with_cache_mode($mode, sub {
            my ($n, $start, $elapsed) = (0, time, 0);
            while (($elapsed = time - $start) < $opt{time}) {
                $code->() for 1 .. 10;
                $n += 10;
            }
            push @{ $samples{$name} }, $elapsed / $n * 1e6;
        });
    }
}
Vips::cache_set_max($default_cache);

my %result;
for my $name (keys %samples) {
    my @sorted = sort { $a <=> $b } @{ $samples{$name} };
    $result{$name} = $sorted[$#sorted / 2];    # median
}

my %reference;
if ($opt{compare}) {
    open my $f, '<', $opt{compare} or die "$opt{compare}: $!";
    while (<$f>) {
        next if /^#/;
        my ($name, $us) = split /\t/;
        $reference{$name} = $us;
    }
}

my $slower = 0;
printf "# libvips %s, perl %vd, %s call syntax\n", Vips::version_string(), $^V,
    $FLAT ? 'flat' : 'arrayref';
for my $s (@scenarios) {
    my $name = $s->[0];
    next unless defined $result{$name};
    my $line = sprintf "%-18s %10.3f us", $name, $result{$name};
    if (defined(my $ref = $reference{$name})) {
        my $delta = ($result{$name} - $ref) / $ref * 100;
        my $mark = $delta > $opt{threshold} ? 'SLOWER' : $delta < -$opt{threshold} ? 'faster' : '';
        $slower++ if $mark eq 'SLOWER';
        $line .= sprintf "   ref %10.3f us  %+6.1f%%  %s", $ref, $delta, $mark;
    }
    print "$line\n";
}

if ($opt{save}) {
    open my $f, '>', $opt{save} or die "$opt{save}: $!";
    printf $f "# libvips %s, perl %vd\n", Vips::version_string(), $^V;
    printf $f "%s\t%.4f\n", $_->[0], $result{ $_->[0] } for grep { defined $result{ $_->[0] } } @scenarios;
    print "saved to $opt{save}\n";
}

exit($slower ? 1 : 0);
