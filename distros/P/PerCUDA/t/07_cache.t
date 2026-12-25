use v5.40;
use Test2::V0;
use File::Temp ();
use lib 't/lib';
use PerCUDATest;
use PerCUDA;

skip_all 'no GPU' unless gpu_available();

my $dir  = File::Temp->newdir;
my %args = (
    engine    => 'gpu',
    cache_dir => "$dir",
    argument  => [ in => 'f', out => 'f' ],
    returns   => ['out'],
    source    => 'my $x = thread_index(); $out->[$x] = $in->[$x] * 2;',
);

sub cache_files () { glob "$dir/*.bin" }

is scalar PerCUDA->new(%args)->run([ 1 .. 4 ], []), [ 2, 4, 6, 8 ], 'first run compiles';
my @files = cache_files();
is scalar @files, 1, 'compiled image is cached';

my $r = PerCUDA->new(%args);
ok $r->{engine}{kernel}{from_cache}, 'second object loads the cache';
is scalar $r->run([ 1 .. 4 ], []), [ 2, 4, 6, 8 ], 'cached image runs';

# A cache file that is damaged is never loaded blindly (see t/21_cache_file.t
# for the format); without the checksum header it is compiled again at once.
my $good = do { open my $in, '<:raw', $files[0] or die $!; local $/; <$in> };

sub damage ($content) {
    open my $out, '>:raw', $files[0] or die $!;
    print {$out} $content;
    close $out;
    return;
}
damage('not a cubin');
my $broken = PerCUDA->new(%args);
ok !$broken->{engine}{kernel}{from_cache}, 'a cache entry without the header is not loaded';
is scalar $broken->run([ 1 .. 4 ], []), [ 2, 4, 6, 8 ], 'run compiles again';
is -s $files[0],                        length $good,   'the cache entry is replaced';

# The images below carry a valid header (the checksum matches what is cut
# short): the driver is the one to refuse them, either when loading or at the
# first use of the kernel (a lookup in a cut image fails with CUDA_ERROR_OUT_OF_MEMORY).
my $image = substr $good, length PerCUDA::Compiler::entry('');
for my $length (100, 1000, int(length($image) / 2)) {
    damage(PerCUDA::Compiler::entry(substr $image, 0, $length));
    for my $round (1, 2) {
        my $again = PerCUDA->new(%args);
        is scalar $again->run([ 1 .. 4 ], []), [ 2, 4, 6, 8 ],
            "an image cut to $length bytes, runner $round: recompiled";
    }
    is -s $files[0], length $good, "an image cut to $length bytes: the entry is replaced";
    my $after = PerCUDA->new(%args);
    ok $after->{engine}{kernel}{from_cache}, 'and used afterwards';
    is scalar $after->run([ 1 .. 4 ], []), [ 2, 4, 6, 8 ], 'it runs';
}

done_testing;
