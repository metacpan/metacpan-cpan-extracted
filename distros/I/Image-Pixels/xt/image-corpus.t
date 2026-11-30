#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Temp ();

# The files in t/data/images are written by tools/image-corpus.pl, which is
# kept beside the source and is not in the tarball. Here they are made again
# from nothing and held to the ones that ship.

my $script = 'tools/image-corpus.pl';
my $kept   = 't/data/images';
plan skip_all => "$script is not here" unless -f $script;

my @homes = grep { -d } map { ("$_/jpeg-turbo/bin", "$_/giflib/bin") } '/opt/homebrew/opt', '/usr/local/opt';
local $ENV{PATH} = join ':', @homes, $ENV{PATH} // '';

for my $tool (qw(magick identify sips file cjpeg djpeg wrjpgcom rdjpgcom
    cwebp dwebp webpmux webpinfo img2webp gif2webp gifbuild giftext)) {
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

# What the list says the reader must report for each file, without the note,
# which holds what each tool said and so belongs to the tools that were run.
sub labels {
    my ($dir) = @_;
    return [ map { join "\t", (split /\t/)[0 .. 7] } grep { !/^#/ && /\S/ } split /\n/, slurp("$dir/manifest.txt") ];
}

my $made = File::Temp::tempdir(CLEANUP => 1) . '/images';
my $said = `"$^X" "$script" "$made" 2>&1`;
is($?, 0, 'the files are made again from nothing') or diag $said;

is_deeply([ names($made) ], [ names($kept) ], 'the same files by name');
is_deeply(labels($made), labels($kept), 'with the same size, format and turning set down for each');

SKIP: {
    my @other = $said =~ /^(\S+ is \S+, the shipped files were made with \S+)/mg;
    skip 'a tool here is another version, so its bytes are its own: ' . join(', ', @other), 2 if @other;
    my @differ = grep { slurp("$made/$_") ne slurp("$kept/$_") } grep { -f "$kept/$_" } names($made);
    is_deeply(\@differ, [], 'and every file byte for byte, the list among them');
    unlike(slurp("$kept/manifest.txt"), qr{/Users/|/home/|/private/|/tmp/}, 'the list names no place on the machine that made it');
}

done_testing;
