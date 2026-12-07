#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use File::Temp ();
use Video::Frames;

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, $_)) for qw(frames.pl written-files.pl);

my $dir = File::Temp::tempdir(CLEANUP => 1);

# The same frames and the same settings give the same file, byte for byte,
# on every machine. The digests here were written by one build, and every
# build that runs this is held to them.
my %want;
{
    open my $list, '<', File::Spec->catfile($here, 'data', 'written', 'manifest.txt') or die "no list of written files: $!";
    while (my $line = <$list>) {
        $want{$1} = [ $2, $3, $4 ] if $line =~ /^(\S+) ([0-9a-f]{64}) (\d+) (\d+)$/;
    }
}
my @files = WrittenFiles::list();
is(scalar keys %want, scalar @files, 'a digest is kept for each of the ' . scalar(@files) . ' files');

for my $file (@files) {
    my ($name, %how) = @$file;
    my ($digest, $about) = WrittenFiles::digest(File::Spec->catfile($dir, $name), %how);
    is($digest, $want{$name}[0], "$name is written to the bytes it was first written to");
    is_deeply([ $about->{bytes}, $about->{level} ], [ @{ $want{$name} }[ 1, 2 ] ], 'of that length, at that level') if $name =~ /-64-/;
}

# Written twice in one process, the second time with every piece of memory
# handed out full of another pattern: the same bytes. Memory that was read
# before it was written shows here on any machine.
{
    my ($name, %how) = @{ $files[4] };
    Video::Frames::_allocator_hook(-1, 0xA5);
    my ($first) = WrittenFiles::digest(File::Spec->catfile($dir, 'first.mp4'), %how);
    Video::Frames::_allocator_hook(-1, 0x3C);
    my ($second) = WrittenFiles::digest(File::Spec->catfile($dir, 'second.mp4'), %how);
    Video::Frames::_allocator_hook(-1, 0x00);
    my ($third) = WrittenFiles::digest(File::Spec->catfile($dir, 'third.mp4'), %how);
    Video::Frames::_allocator_restore();
    is($second, $first, 'a file written twice, from memory full of one pattern and of another, is the same bytes');
    is($third, $first, 'and from memory full of noughts');
    is($first, $want{$name}[0], 'which are the bytes that are kept');
    # And read back: what a reader gives does not depend on what its
    # memory held either.
    my @read;
    for my $pattern (0xA5, 0x3C) {
        Video::Frames::_allocator_hook(-1, $pattern);
        my $back = Video::Frames::reader(File::Spec->catfile($dir, 'first.mp4'));
        push @read, join '', map { $back->frame($_) } 0 .. $back->info->{frames} - 1;
        undef $back;
    }
    Video::Frames::_allocator_restore();
    is($read[1], $read[0], 'and its frames read back twice, from memory of two patterns, are the same frames');
}

done_testing;
