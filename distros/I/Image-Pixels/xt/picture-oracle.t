#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Spec ();
use File::Temp ();

# The pictures of t/data/pictures are written by tools/picture-oracle.pl,
# which is kept beside the source and is not in the tarball. Here they are
# made again from nothing and held to the ones that ship, the list of what
# each must be read as among them.
#
# A coder from outside writes other bytes for the same picture from one of
# its versions to the next. So where the tools here are not the versions the
# list says it was made with, there is nothing to compare, and that is said.

my $script = 'tools/picture-oracle.pl';
my $kept   = 't/data/pictures';
plan skip_all => "$script is not here" unless -f $script;

my @homes = grep { -d } map { "$_/jpeg-turbo/bin" } '/opt/homebrew/opt', '/usr/local/opt';
my %tool;
for my $name (qw(magick cjpeg djpeg cwebp dwebp webpmux cc)) {
    my ($found) = grep { defined && -x } $ENV{ uc $name }, map { File::Spec->catfile($_, $name) } File::Spec->path, @homes;
    plan skip_all => "$name is not here, and the pictures cannot be made again without it" unless $found;
    $tool{$name} = $found;
}

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

my ($with) = slurp("$kept/manifest.txt") =~ /^# Made and read with (.*)\.$/m;
my ($magick) = `"$tool{magick}" -version 2>&1` =~ /\AVersion: (ImageMagick \S+)/;
my ($jpeg)   = `"$tool{djpeg}" -version 2>&1` =~ /(libjpeg-turbo version \S+)/;
my ($webp)   = `"$tool{dwebp}" -version 2>&1` =~ /\A(\S+)/;
my $here = join '', $magick // 'no ImageMagick', ', ', $jpeg // 'no libjpeg-turbo', ' and libwebp ', $webp // 'none';
plan skip_all => "the pictures were made with $with, and what is here is $here" unless defined $with && $with eq $here;

my $made = File::Spec->catdir(File::Temp::tempdir(CLEANUP => 1), 'pictures');
my $said = `"$^X" "$script" "$made" 2>&1`;
is($?, 0, "$script runs") or diag $said;

opendir my $dh, $kept or die "cannot read $kept: $!";
my @kept = sort grep { !/\A\./ } readdir $dh;
closedir $dh;
opendir $dh, $made or die "cannot read $made: $!";
my @made = sort grep { !/\A\./ } readdir $dh;
closedir $dh;

is_deeply(\@made, \@kept, 'it writes the files that ship, and no others');
my @differ = grep { -f "$made/$_" && slurp("$made/$_") ne slurp("$kept/$_") } @kept;
is_deeply(\@differ, [], 'and each of them byte for byte, the list among them');
cmp_ok(scalar @kept, '>=', 200, 'which is two hundred files and more');

done_testing;
