#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Spec ();
use File::Temp ();

# The files in t/data/pixels, the second set of pictures, are written by
# tools/pixel-corpus.pl, which is kept beside the source and is not in the
# tarball. Here they are made again from nothing and held to the ones that
# ship. The tool takes no digest on this dist's word: it has every picture
# decoded by a decoder from somewhere else as it is made, and it stops,
# writing nothing, where the two disagree. So that it ends well at all says
# the decoders here and the ones there still give the same pixels.

my $script = 'tools/pixel-corpus.pl';
my $kept   = 't/data/pixels';
plan skip_all => "$script is not here" unless -f $script;
plan skip_all => 'Compress::Zlib is not here, and the tool writes its PNG files with it'
    unless eval { require Compress::Zlib; 1 };

my @homes = grep { -d } map { "$_/jpeg-turbo/bin" } '/opt/homebrew/opt', '/usr/local/opt';
local $ENV{PATH} = join ':', @homes, $ENV{PATH} // '';

for my $tool (qw(magick cjpeg djpeg cwebp dwebp webpmux webpinfo)) {
    my ($found) = grep { -x "$_/$tool" } split /:/, $ENV{PATH};
    plan skip_all => "$tool is not here, and the files cannot be made again without it" unless $found;
}

sub names {
    my ($dir) = @_;
    opendir my $handle, $dir or die "cannot read $dir: $!";
    my @names = sort grep { -f "$dir/$_" } readdir $handle;
    closedir $handle;
    return @names;
}

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

# What the list says of each file: its line, without the line above it,
# which says how the file was made and so belongs to the tools that made it.
sub labels {
    my ($dir) = @_;
    return [ grep { !/^#/ && /\S/ } split /\n/, slurp("$dir/manifest.txt") ];
}

# The tool decodes with the dist as it is built here, so it is given the
# places this test was given to find it in.
my @perl = map { '"-I' . File::Spec->rel2abs($_) . '"' } grep { !ref && -d } @INC;
my $made = File::Temp::tempdir(CLEANUP => 1) . '/pixels';
my $said = `"$^X" @perl "$script" "$made" 2>&1`;
is($?, 0, 'the files are made again from nothing, each one held to a decoder from somewhere else') or diag $said;

is_deeply([ names($made) ], [ names($kept) ], 'the same files by name');
is_deeply(labels($made), labels($kept), 'with the same size and the same digest of its pixels set down for each');

SKIP: {
    my @other = $said =~ /^(\S+ is \S+ and the shipped corpus was made with \S+): /mg;
    skip 'a tool here is another version, so its bytes are its own: ' . join(', ', @other), 2 if @other;
    my @differ = grep { slurp("$made/$_") ne slurp("$kept/$_") } grep { -f "$kept/$_" } names($made);
    is_deeply(\@differ, [], 'and every file byte for byte, the list among them');
    unlike(slurp("$kept/manifest.txt"), qr{/Users/|/home/|/private/|/tmp/}, 'the list names no place on the machine that made it');
}

done_testing;
