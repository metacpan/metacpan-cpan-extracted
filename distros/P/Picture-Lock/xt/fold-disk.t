#!perl
use 5.016;
use strict;
use warnings;
use feature qw(fc unicode_strings);
use Test::More;
use File::Temp ();
use Unicode::Normalize ();
use Picture::Lock;

# verify --portable says that two names are one where capital and small
# letters, or two ways of writing an accented letter, are not told apart. A
# disk that does not tell them apart is the judge of that, and a Mac has
# one. So here every letter that has another case, or comes apart, is made
# as a name on this disk, and the disk is asked whether its other forms are
# there. What the disk says of each pair is held to what the engine says.
#
# This is an author's test: it wants a disk that folds names, and it makes
# some thousands of files.

my $dir = File::Temp::tempdir(CLEANUP => 1);

sub bytes { my ($text) = @_; utf8::encode($text); return $text }

sub made {
    my ($path) = @_;
    open my $out, '>', $path or return 0;
    close $out;
    return 1;
}

made("$dir/probe-a") or die "cannot write in $dir: $!";
plan skip_all => 'this disk tells a capital letter from a small one, so it is no judge' unless -e "$dir/PROBE-A";

sub one_name { return (Picture::Lock::_name_folded(bytes($_[0])))[0] eq (Picture::Lock::_name_folded(bytes($_[1])))[0] }

my ($rooms, $asked, $refused) = (0, 0, 0);
my @differ;

# Whether the disk takes the second name for the first, in a directory of
# their own. undef where it will not make the first at all: a letter newer
# than this system knows.
sub disk_says {
    my ($first, $second) = @_;
    my $room = "$dir/r" . ++$rooms;
    mkdir $room or die "cannot make $room: $!";
    my $is = made("$room/" . bytes($first)) ? (-e "$room/" . bytes($second) ? 1 : 0) : undef;
    unlink glob "$room/*";
    rmdir $room;
    return $is;
}

sub tried {
    my ($first, $second) = @_;
    return if $first eq $second;
    my $disk = disk_says($first, $second);
    if (!defined $disk) {
        $refused++;
        return;
    }
    $asked++;
    push @differ, sprintf '%s / %s: the disk says %s', (map { join '.', map { sprintf '%04X', ord } split // } $first, $second), ($disk ? 'one' : 'two')
        if $disk != (one_name($first, $second) ? 1 : 0);
}

for my $point (0x41 .. 0x2FFFF) {
    next if $point >= 0xD800 && $point <= 0xDFFF;
    my $letter = chr $point;
    next if $letter =~ m{[/\x00-\x1f]};
    my %forms = map { $_ => 1 } fc($letter), uc($letter), lc($letter), Unicode::Normalize::NFD($letter), Unicode::Normalize::NFD(fc($letter));
    delete $forms{$letter};
    next unless %forms;
    tried("n$letter", "n$_") for grep { !m{/} } sort keys %forms;
}

# And pairs the engine says are two, which a disk that folded more would
# take for one.
tried(@$_) for [ "n\x{131}", 'nI' ], [ "n\x{131}", 'ni' ], [ "n\x{130}", 'ni' ], [ "n\x{ff21}", 'na' ], [ "n\x{2460}", 'n1' ], [ "n\x{fb01}", "n\x{fb02}" ],
    [ 'na', 'nb' ], [ "n\x{e9}", 'ne' ], [ "n\x{3b1}\x{345}\x{301}", "n\x{3b1}\x{301}\x{3b9}" ], [ "na\x{301}\x{323}", "na\x{323}\x{301}" ];

cmp_ok($asked, '>', 2000, "the disk was asked of $asked pairs of names, and would not make $refused that are newer than it knows");
is(join("\n", @differ[ 0 .. ($#differ > 19 ? 19 : $#differ) ]), '', 'and the engine says of each what the disk says: one name, or two');
diag scalar(@differ) . ' pairs differ in all' if @differ;

done_testing;
