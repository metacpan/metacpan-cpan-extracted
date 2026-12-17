package System::InvAndConf::Storage::Inventory::GEOM;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);

=head1 NAME

System::InvAndConf::Storage::Inventory::GEOM - FreeBSD GEOM list parsing

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Storage::Inventory::GEOM;

    my $geoms = System::InvAndConf::Storage::Inventory::GEOM::parse_list( System::InvAndConf::Util::run_command( 'gpart', 'list' ) );

=head1 DESCRIPTION

Every GEOM class's C<list> command prints the same layout, so one
parser serves C<gpart list> for L<System::InvAndConf::Storage::Inventory::Partitions> and
C<gmirror list> for L<System::InvAndConf::Storage::Inventory::StoragePools>.

=head1 FUNCTIONS

=head2 parse_list

Parses the output of a GEOM class's C<list> command into an array ref of
hash refs, one per geom, with C<name>, C<fields>, a hash ref of the
geom's own fields, and C<providers> and C<consumers>, array refs of
hash refs of their fields, including C<Name>.

    my $geoms = parse_list($text);
    # [ { name => 'ada0', fields => { scheme => 'GPT', ... },
    #     providers => [ { Name => 'ada0p1', Mediasize => '524288 (512K)', ... } ], consumers => [ ... ] } ]

=cut

sub parse_list {
	my ($text) = @_;

	my @geoms;
	foreach my $block ( split( /(?=^Geom name: )/m, $text // '' ) ) {
		next if $block !~ /\AGeom name:\s+(\S+)/;
		my $name = $1;
		my %geom = (
			name      => $name,
			fields    => {},
			providers => [],
			consumers => [],
		);
		my $section;
		my $item;
		foreach my $line ( split( /\n/, $block ) ) {
			if ( $line =~ /\A(Providers|Consumers):\s*\z/ ) {
				$section = lc($1);
				$item    = undef;
			} elsif ( defined($section) && $line =~ /\A[0-9]+\.\s+Name:\s+(\S+)/ ) {
				$item = { Name => $1 };
				push( @{ $geom{$section} }, $item );
			} elsif ( $line =~ /\A\s*(\w+):\s*(.*?)\s*\z/ ) {
				if ( defined($item) ) {
					$item->{$1} //= $2;
				} elsif ( !defined($section) ) {
					$geom{fields}{$1} //= $2;
				}
			}
		} ## end foreach my $line ( split( /\n/, $block ) )
		push( @geoms, \%geom );
	} ## end foreach my $block ( split( /(?=^Geom name: )/m,...))

	return \@geoms;
} ## end sub parse_list

1;
