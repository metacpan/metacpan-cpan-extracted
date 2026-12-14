#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Spec ();
use File::Temp ();
use Video::Kaleidoscope qw(kaleidoscope);

# A reader of metadata from outside: the one macOS has, through the small
# Swift tool that Video::Frames keeps among its own tools. It is shown a
# video a kaleidoscope wrote with a title, its recipe and its chapters,
# and what it says is held to what was asked for.
#
# The tool is not shipped with either dist. VIDEO_FRAMES_TOOLS names the
# directory it is in, and the tree beside this one is looked in otherwise.

plan skip_all => 'this is for macOS, whose reader it asks' unless $^O eq 'darwin';
my $tools = $ENV{VIDEO_FRAMES_TOOLS} // File::Spec->catdir(File::Spec->updir, 'Video-Frames', 'tools');
my $tool = File::Spec->catfile($tools, 'apple-meta.swift');
plan skip_all => "the tool that asks Apple's reader is not at $tool" unless -f $tool;
chomp(my $swiftc = `which swiftc 2>/dev/null`);
plan skip_all => 'there is no swiftc here' unless $swiftc;

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }

my $log = `"$swiftc" -O -o "$dir/apple-meta" "$tool" 2>&1`;
is($?, 0, 'the tool compiles') or BAIL_OUT($log);

# What Apple's reader says of a file: the value of each item under its
# key, and each chapter as where it begins, in what ticks, and its title.
sub apple_says {
    my ($file) = @_;
    my %said = (items => {}, chapters => []);
    for my $line (split /\n/, `"$dir/apple-meta" "$file" 2>/dev/null`) {
        my ($what, @rest) = split /\t/, $line;
        if ($what eq 'item') {
            my ($format, $key, $type, $value) = @rest;
            $_ = $_ eq '-' ? '' : pack 'H*', $_ for $key, $value;
            push @{ $said{items}{$key} }, $value;
        } elsif ($what eq 'chapter') {
            push @{ $said{chapters} }, [ @rest[ 0, 1 ], $rest[2] eq '-' ? '' : pack 'H*', $rest[2] ];
        }
    }
    $said{ended} = $?;
    return \%said;
}

my $k = kaleidoscope(colours => [ '#ff0044', '#ffd400', '#0b3d91' ], seeds => [ 'tulip', [ 'amber', 2 ], "caf\xC3\xA9" ], size => 64, seconds => 1, blend => 0);
$k->write(path('said.mp4'), meta => { title => "Caf\x{E9}", artist => 'LNATION' }, recipe => 1, chapters => 1);
my $said = apple_says(path('said.mp4'));
is($said->{ended}, 0, "Apple's reader opens a kaleidoscope that says things of itself");
is_deeply([ $said->{items}{"\xA9nam"}, $said->{items}{"\xA9ART"} ], [ ["Caf\xC3\xA9"], ['LNATION'] ], 'and gives its title and its artist');
is_deeply([ map { $said->{items}{"kaleidoscope.$_"} } qw(colours seeds seed.1 seed.2 seed.2.seconds seed.3 size) ],
          [ ['ff0044 ffd400 0b3d91'], ['3'], ['tulip'], ['amber'], ['2'], ["caf\xC3\xA9"], ['64'] ], 'the keys of its recipe, each under its own name');
is_deeply([ map { [ $_->[0] * 30 / $_->[1], $_->[2] ] } @{ $said->{chapters} } ], [ [ 0, 'tulip' ], [ 30, 'amber' ], [ 90, "caf\xC3\xA9" ] ],
          'and its three chapters, each at the frame its seed begins at, with the seed as its title');

done_testing;
