#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Temp ();

# The files in t/data/meta are written by tools/meta-corpus.pl, which is
# kept beside the source and is not in the tarball. Here they are made again
# from nothing and held to the ones that ship. The script stops when a
# program from outside reads another thing out of a file than was put into
# it, so that it runs to its end is itself what is looked for.

my $script = 'tools/meta-corpus.pl';
my $kept   = 't/data/meta';
plan skip_all => "$script is not here" unless -f $script;
plan skip_all => 'Compress::Zlib is not here, and the files cannot be made again without it' unless eval { require Compress::Zlib; 1 };

my @homes = grep { -d } map { ("$_/jpeg-turbo/bin", "$_/giflib/bin") } '/opt/homebrew/opt', '/usr/local/opt';
local $ENV{PATH} = join ':', @homes, $ENV{PATH} // '';

for my $tool (qw(magick cjpeg djpeg wrjpgcom rdjpgcom cwebp webpmux gifsicle pngcheck)) {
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

# What the list says a reader must find in each file, without the lines
# before each that say which tool was asked what: those belong to the tools
# that were run.
sub labels {
    my ($dir) = @_;
    return [ grep { !/^#/ && /\S/ } split /\n/, slurp("$dir/manifest.txt") ];
}

my $made = File::Temp::tempdir(CLEANUP => 1) . '/meta';
my $said = `"$^X" "$script" "$made" 2>&1`;
is($?, 0, 'the files are made again from nothing, and every program from outside reads out of them what was put in') or diag $said;

is_deeply([ names($made) ], [ names($kept) ], 'the same files by name');

SKIP: {
    my @other = $said =~ /^(\S+ is \S+, the shipped files were made with \S+)/mg;
    # What a tool writes is the tool's, and so is the list where it holds
    # the digest of a thing no tool wrote: there is none such here, so the
    # list is the same whatever the tools are.
    is_deeply(labels($made), labels($kept), 'with the same things set down to be found in each');
    skip 'a tool here is another version, so its bytes are its own: ' . join(', ', @other), 2 if @other;
    my @differ = grep { slurp("$made/$_") ne slurp("$kept/$_") } grep { -f "$kept/$_" } names($made);
    is_deeply(\@differ, [], 'and every file byte for byte, the list among them');
    unlike(slurp("$kept/manifest.txt"), qr{/Users/|/home/|/private/|/tmp/}, 'the list names no place on the machine that made it');
}

done_testing;
