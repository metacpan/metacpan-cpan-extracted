#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use File::Temp ();
use Video::Kaleidoscope;

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, 'written-files.pl'));

my $dir = File::Temp::tempdir(CLEANUP => 1);

# The same colours, the same seed and the same settings give the same
# file, byte for byte, on every machine. The digests here were written by
# one build, and every build that runs this is held to them. They change
# when the look changes or the coding of Video::Frames does, and for no
# other reason.
my %want;
{
    open my $list, '<', File::Spec->catfile($here, 'data', 'written', 'manifest.txt') or die "no list of written files: $!";
    while (my $line = <$list>) {
        $want{$1} = [ $2, $3, $4, $5 ] if $line =~ /^(\S+) ([0-9a-f]{64}) (\d+) (\d+) (\d+)$/;
    }
}
my @files = WrittenFiles::list();
is(scalar @files, 24, 'twenty-four files are promised: six at 64 a side, two at 180, one wide, one tall, a chain of three seeds, six solid ones, a chain of a flat seed and a solid one, three down a tube, a chain of all three kinds and two that zoom in');
is(scalar keys %want, scalar @files, 'and a digest is kept for each');

for my $file (@files) {
    my ($name, %how) = @$file;
    my ($digest, $about) = WrittenFiles::digest(File::Spec->catfile($dir, $name), %how);
    is($digest, $want{$name}[0], "$name is written to the bytes it was first written to");
    is_deeply([ @$about{qw(bytes frames level)} ], [ @{ $want{$name} }[ 1 .. 3 ] ], 'of that length, with those frames, at that level');
}

# Written again in the same process, by another kaleidoscope made the
# same: the same bytes.
{
    my ($name, %how) = @{ $files[3] };
    my ($digest) = WrittenFiles::digest(File::Spec->catfile($dir, 'again.mp4'), %how);
    is($digest, $want{$name}[0], "$name written a second time is the same bytes");
    my ($other) = WrittenFiles::digest(File::Spec->catfile($dir, 'other.mp4'), %how, seed => 'glasses');
    isnt($other, $digest, 'and another seed is another file');
}

done_testing;
