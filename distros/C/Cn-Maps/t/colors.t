# The table of color types in the POD agrees with the colors in the code: the same types, their
# lightness, and the types that each cannot share a map with.
require 5.014;
use strict;
use warnings FATAL => 'all';
use Test::More;
use Cn::Maps;

my %row;	# type => [ L* as printed, "type type ..." that it clashes with, sorted ]
open my $fh, '<', $INC{'Cn/Maps.pm'} or die "can't read $INC{'Cn/Maps.pm'}: $!";
while (<$fh>) {
	last if /^__DATA__/;
	next unless /^ (\w+) {2,}\w[\w ]*? {2,}(\d+|--)  yes(?:, but not with ((?:(?:[a-z]\d|gray)\b ?)+))?/;
	$row{$1} = [ $2, join ' ', sort split ' ', $3 // '' ];
}
close $fh;

my @types = qw(d1 d2 d3 d4 d5 s1 s2 s3 s4 c1 c2 c3 g1 gray none unread);
is_deeply([ sort keys %row ], [ sort @types ], 'the table lists every type');
is($row{unread}[0], '--', 'unread is a pattern, with no lightness');
my %light = map { $_ => $row{$_}[0] } grep { $_ ne 'unread' } @types;
foreach my $type (sort keys %light) {
	my $hex = { d1 => '#72131b', d2 => '#af3629', d3 => '#ce702f', d4 => '#d4a844', d5 => '#badca0',
		s1 => '#b6d2ed', s2 => '#6aa3d6', s3 => '#256faa', s4 => '#0d3b66', c1 => '#0d3b66',
		c2 => '#ce702f', c3 => '#a4dfb2', g1 => '#4f9d5d', gray => '#adadad', none => '#ffffff' }->{$type};
	is(sprintf('%.0f', Cn::Maps::_lightness($hex)), $light{$type}, "$type: lightness");
	my @clash = grep { $_ ne $type && Cn::Maps::_gray_clash($type, $_) } sort keys %light;
	is("@clash", $row{$type}[1], "$type: the types it cannot be used with");
}
done_testing;
