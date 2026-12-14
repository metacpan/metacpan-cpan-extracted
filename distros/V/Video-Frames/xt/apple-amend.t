#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Spec ();
use File::Temp ();
use Video::Frames;

# Files that the writer of macOS made, amended here, and then read by the
# reader of macOS: it gives every frame exactly as it gave it before, and
# says the metadata the file was amended with.

plan skip_all => 'this is for macOS, whose reader it asks' unless $^O eq 'darwin';
plan skip_all => 'run from the dist\'s own directory, with its tools' unless -f 'tools/apple-meta.swift' && -f 't/frames.pl';
chomp(my $swiftc = `which swiftc 2>/dev/null`);
plan skip_all => 'there is no swiftc here' unless $swiftc;

require './t/frames.pl';
require './t/meta-reference.pl';

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }
sub slurp { my ($p) = @_; open my $in, '<:raw', $p or die "cannot read $p: $!"; local $/; return scalar <$in> }

for my $tool (qw(apple-meta apple-frames)) {
    my $log = `"$swiftc" -O -o "$dir/$tool" tools/$tool.swift 2>&1`;
    is($?, 0, "tools/$tool.swift compiles") or BAIL_OUT($log);
}

sub apple_says {
    my ($file) = @_;
    my %said = (items => {});
    for my $line (map { [ split /\t/ ] } split /\n/, `"$dir/apple-meta" "$file" 2>/dev/null`) {
        my ($what, @rest) = @$line;
        if ($what eq 'item') {
            my ($format, $key, $type, $value) = @rest;
            $_ = $_ eq '-' ? '' : pack 'H*', $_ for $key, $value;
            push @{ $said{items}{$key} }, $value;
        } else {
            $said{$what} = \@rest;
        }
    }
    $said{ended} = $?;
    return \%said;
}
sub apple_frames {
    my ($file) = @_;
    my $said = `"$dir/apple-frames" "$file" "$dir/out.yuv" 2>/dev/null`;
    return $said . ($? == 0 ? slurp("$dir/out.yuv") : 'NOT READ');
}

my $day = 1_797_120_000;
for my $case ([ 'apple-front.m4v', 'moov in front', 'm4v' ], [ 'apple-itunes.m4v', 'moov behind', 'm4v' ], [ 'apple-keys.mov', 'keys, in a .mov', 'mov' ], [ 'apple-3gpp.mp4', '3GPP boxes', 'mp4' ]) {
    my ($name, $what, $kind) = @$case;
    my $from = File::Spec->catfile('t', 'data', 'outside', $name);
    my $to = path("amended.$kind");
    my $before = apple_frames($from);
    my @change = (MetaReference::text(title => 'Amended here'), MetaReference::text(comment => "caf\xC3\xA9"), MetaReference::key('org.example.amended', 'yes'),
                  MetaReference::head(made => $day + 24_107 * 86_400), MetaReference::head(language => 'deu'), MetaReference::head(rotation => 90));
    my @r = Video::Frames::_amend($from, $to, \@change);
    is_deeply([ @r[ 0 .. 2 ] ], [ 0, 0, 0 ], "Apple's file with $what is amended");
    my $said = apple_says($to);
    is($said->{ended}, 0, "and Apple's reader opens it");
    ok(length $before > 100 && apple_frames($to) eq $before, 'and gives its size, its count, its rate and every frame exactly as before');
    is_deeply([ $said->{items}{"\xA9nam"}, $said->{items}{"\xA9cmt"}, $said->{items}{'org.example.amended'} ], [ ['Amended here'], ["caf\xC3\xA9"], ['yes'] ], 'it says the title, the comment and the key that were set');
    is_deeply([ $said->{made}, $said->{language}, $said->{transform} ], [ [$day], ['deu'], [ 0, 1, -1, 0, 48, 0 ] ], 'and the day, the language and the quarter turn');
    @r = Video::Frames::_amend($to, path("cleared.$kind"), [], 1);
    $said = apple_says(path("cleared.$kind"));
    ok($r[0] == 0 && apple_frames(path("cleared.$kind")) eq $before, 'cleared, it still gives every frame exactly');
    is_deeply([ scalar keys %{ $said->{items} }, $said->{language}, $said->{transform} ], [ 0, ['und'], [ 1, 0, 0, 1, 0, 0 ] ], 'and says no metadata, no language and no turn');
}

# Chapters set in Apple's own files, shown by Apple's reader.
for my $case ([ 'apple-front.m4v', 'moov in front', 'm4v' ], [ 'apple-itunes.m4v', 'moov behind', 'm4v' ], [ 'apple-head.mov', 'a turned picture, in a .mov', 'mov' ]) {
    my ($name, $what, $kind) = @$case;
    my $from = File::Spec->catfile('t', 'data', 'outside', $name);
    my $to = path("chapters.$kind");
    my $before = apple_frames($from);
    my @chapters = (MetaReference::chapter(0, 'Opening'), MetaReference::chapter(1, "Second, caf\xC3\xA9"), MetaReference::chapter(3, 'Last'));
    my @r = Video::Frames::_amend($from, $to, \@chapters);
    my $said = apple_says($to);
    is_deeply([ @r[ 0 .. 2 ], $said->{ended} ], [ 0, 0, 0, 0 ], "Apple's file with $what is given three chapters, and Apple's reader opens it");
    my @shown = map { [ split /\t/ ] } grep { /^chapter\t/ } split /\n/, `"$dir/apple-meta" "$to" 2>/dev/null`;
    is_deeply([ map { [ $_->[1] * 30 / $_->[2], $_->[3] eq '-' ? '' : pack 'H*', $_->[3] ] } @shown ], [ [ 0, 'Opening' ], [ 1, "Second, caf\xC3\xA9" ], [ 3, 'Last' ] ],
              'it shows all three, each at the time of its frame, with its title');
    ok(length $before > 100 && apple_frames($to) eq $before, 'and gives every frame exactly as before');
    @r = Video::Frames::_amend($to, path("fewer.$kind"), [ MetaReference::chapter(0, 'Only one') ]);
    @shown = map { [ split /\t/ ] } grep { /^chapter\t/ } split /\n/, `"$dir/apple-meta" "$dir/fewer.$kind" 2>/dev/null`;
    is_deeply([ $r[0], map { pack 'H*', $_->[3] } @shown ], [ 0, 'Only one' ], 'replaced by one chapter, it shows that one');
    @r = Video::Frames::_amend(path("fewer.$kind"), path("none.$kind"), [ MetaReference::none(MetaReference::chapter(0, '')) ]);
    @shown = grep { /^chapter\t/ } split /\n/, `"$dir/apple-meta" "$dir/none.$kind" 2>/dev/null`;
    ok($r[0] == 0 && !@shown && apple_frames(path("none.$kind")) eq $before, 'and with its chapters removed it shows none, and gives every frame exactly');
}

done_testing;
