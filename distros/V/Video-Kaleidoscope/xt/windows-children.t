#!perl
use 5.010;
use strict;
use warnings;
use Test::More;

# Two ways a test can begin a program and read what it said, each of which
# passes everywhere else and fails on Windows.
#
# An open of '-|' or '|-' with two arguments forks. Windows has no such
# open: perl there runs a command named "-", and nothing is read.
#
# A program's lines end "\r\n" on Windows. A file of them read back raw
# keeps the "\r", and no check that ends a line with "\n" or "$" holds.
# Read as text, the lines end "\n" on every system.
#
# What is held: no file under t/ has either. This reads the tests. It runs
# nothing on Windows.

plan skip_all => "run from the dist's own directory: no t" unless -d 't';

my $forking = qr/\bopen\b[^;\n]*?,\s*(['"])(?:-\||\|-)\1(?!\s*,)/;
my $raw     = qr/\bopen\b[^;\n]*?(['"])<:raw\1[^;\n]*\.txt\b/;

sub slurp { my ($path) = @_; open my $in, '<', $path or die "cannot read $path: $!"; local $/; return scalar <$in> }
sub lines_with {
    my ($path, $shape) = @_;
    my @text = split /\n/, slurp($path);
    return map { "$path line " . ($_ + 1) } grep { $text[$_] =~ $shape } 0 .. $#text;
}

# The controls: each shape is found in the line that had it, and is not
# found in the line that took its place.
like(q{    my $pid = open my $child, '-|';}, $forking, 'an open of -| with two arguments is known for a forking open');
like(q{    open(my $to, "|-") or die;}, $forking, 'and so is one of |-');
unlike(q{        open my $from, '-|', $^X, @inc, $program or die "cannot run perl: $!";}, $forking, 'an open of -| and a list is not one');
like(q{        open my $fh, '<:raw', path("$name.txt") or die $!;}, $raw, 'a file of lines read back raw is known');
unlike(q{        open my $fh, '<', path("$name.txt") or die $!;}, $raw, 'and the same file read as text is not');
unlike(q{    open my $in, '<:raw', path('tainted.mp4.rgba') or die "the frame was not written: $!";}, $raw, 'nor is a file of bytes read raw');

my @files = sort(glob('t/*.t'), glob('t/*.pl'));
cmp_ok(scalar @files, '>=', 30, scalar(@files) . ' files under t are read');
is_deeply([ map { lines_with($_, $forking) } @files ], [], 'none of them begins a program with a forking open');
is_deeply([ map { lines_with($_, $raw) } @files ], [], 'and none reads the lines a program said raw');

done_testing;
