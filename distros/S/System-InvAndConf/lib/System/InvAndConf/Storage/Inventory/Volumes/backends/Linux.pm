package System::InvAndConf::Storage::Inventory::Volumes::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                         qw(-no_match_vars);
use System::InvAndConf::Area                        qw();
use System::InvAndConf::Util                        qw();
use System::InvAndConf::Storage::Inventory::Volumes qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::Volumes::backends::Linux - Linux volumes

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

- lvm :: C<lvs>, if installed, see L</parse_lvs>.

- zfs :: C<zfs list>, if the zfs module is loaded, see
L<System::InvAndConf::Storage::Inventory::Volumes/zvols>.

=head1 METHODS

=head2 collect

Returns a hash ref of C<volumes>, the volume items sorted by pool and
name, C<volumes_unread>, the kinds whose tool is there but failed, such
as C<lvm> when not root, and C<volumes_unread_errors>, those kinds to
why, see L<System::InvAndConf::Area/read_sources>.

=cut

sub collect {
	my $read = System::InvAndConf::Area::read_sources(
		'volumes',
		[
			[
				lvm => sub {
					return [] if !defined( System::InvAndConf::Util::find_in_path('lvs') );
					my $output
						= System::InvAndConf::Util::run_command( 'lvs', '--noheadings', '--separator', '|', '--units',
							'b', '--nosuffix', '-o',
							'vg_name,lv_name,lv_path,lv_size,segtype,lv_attr,origin,pool_lv,lv_uuid' );
					die( 'lvs failed' . "\n" ) if !defined($output);
					return parse_lvs($output);
				} ## end sub
			],
			[
				zfs => sub {
					return [] if !-d System::InvAndConf::Util::root_path('/sys/module/zfs');
					return System::InvAndConf::Storage::Inventory::Volumes::zvols();
				}
			],
		]
	);
	@{ $read->{volumes} } = sort { $a->{pool} cmp $b->{pool} || $a->{name} cmp $b->{name} } @{ $read->{volumes} };

	return $read;
} ## end sub collect

=head2 parse_lvs

Turns C<lvs --noheadings --separator '|' --units b --nosuffix -o
vg_name,lv_name,lv_path,lv_size,segtype,lv_attr,origin,pool_lv,lv_uuid>
output into volume items. A volume whose C<lv_attr> starts with C<s> or
C<S> is a snapshot, a C<thin> one is thin, and C<origin> is the
snapshot's origin, else the thin pool it is in.

    parse_lvs("  vg0|root|/dev/vg0/root|53687091200|linear|-wi-ao----|||AbCd-1234\n");
    # [ { kind => 'lvm', pool => 'lvm/vg0', name => 'root', device => '/dev/vg0/root', size => 53687091200,
    #     type => 'linear', thin => 0, origin => undef, uuid => 'AbCd-1234' } ]

=cut

sub parse_lvs {
	my ($text) = @_;

	my @volumes;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		$line =~ s/\A\s+|\s+\z//g;
		# -1 keeps the empty fields at the end, such as no origin or pool
		my ( $vg, $lv, $path, $size, $segtype, $attr, $origin, $pool_lv, $uuid ) = split( /\|/, $line, -1 );
		next if !defined($uuid);

		my $type = $segtype;
		$type = 'snapshot' if $attr =~ /\A[sS]/;
		my $from = $origin ne '' ? $origin : $pool_lv;
		push(
			@volumes,
			{
				kind   => 'lvm',
				pool   => 'lvm/' . $vg,
				name   => $lv,
				device => $path eq '' ? undef : $path,
				size   => $size,
				type   => $type,
				thin   => $segtype eq 'thin' ? 1     : 0,
				origin => $from eq ''        ? undef : $from,
				uuid   => $uuid,
			}
		);
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return \@volumes;
} ## end sub parse_lvs

1;
