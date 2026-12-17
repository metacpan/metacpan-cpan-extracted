package System::InvAndConf::DMIDecode;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::DMIDecode - dmidecode parsing

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::DMIDecode;

    my $structures = System::InvAndConf::DMIDecode::run(17);
    my $modules    = System::InvAndConf::DMIDecode::memory_modules($structures);

=head1 DESCRIPTION

dmidecode works the same on Linux and FreeBSD, so its parsing is shared
by...

- L<System::InvAndConf::Memory::Inventory::Memory>

- L<System::InvAndConf::Memory::Inventory::Arrays>

- L<System::InvAndConf::CPU::Inventory::CPUs::backends::FreeBSD>

- L<System::InvAndConf::Host::Inventory::Slots>

- L<System::InvAndConf::Host::Inventory::FRU>

- L<System::InvAndConf::BMC::Detect>

It needs root.

=head1 FUNCTIONS

=head2 run

Runs C<dmidecode -t $type> and returns the parsed structures, as from
L</parse>, or undef if dmidecode is not installed or fails.

    my $structures = run(4);

=cut

sub run {
	my ($type) = @_;

	return undef if !defined( System::InvAndConf::Util::find_in_path('dmidecode') );
	my $output = System::InvAndConf::Util::run_command( 'dmidecode', '-t', $type );
	return undef if !defined($output);

	return parse($output);
}

=head2 parse

Parses dmidecode output into an array ref of hash refs, one per
structure, with C<_type> holding the structure name, such as
C<Memory Device>, C<_handle> its handle, such as C<0x003E>, and the rest
the fields as written by dmidecode. A field with no value on its line
and an indented list under it, such as a slot's C<Characteristics> or a
CPU's C<Flags>, is an array ref of the list's lines.

    my $structures = parse($text);
    # [ { _type => 'Memory Device', _handle => '0x003F', Size => '16 GB', Locator => 'ChannelA-DIMM0', ... } ]

=cut

sub parse {
	my ($text) = @_;

	my @structures;
	# Each structure starts with a line such as "Handle 0x0004, DMI type 4,
	# 48 bytes", split on rather than the blank line after, which copied
	# output can lose.
	foreach my $block ( split( /^(?=Handle 0x)/m, $text // '' ) ) {
		my @lines = grep { /\S/ } split( /\n/, $block );
		# Skip anything before the handle line, such as the version header.
		while ( defined( $lines[0] ) && $lines[0] !~ /\AHandle / ) {
			shift(@lines);
		}
		next if !defined( $lines[0] );
		my ($handle) = shift(@lines) =~ /\AHandle (0x[0-9A-Fa-f]+)/;
		my $name = shift(@lines);
		next if !defined($name);
		my %structure = ( _type => $name, _handle => $handle );
		my $list_field;
		foreach my $line (@lines) {
			if ( $line =~ /\A\t([^\t:][^:]*):\s*(.*)\z/ ) {
				my ( $field, $value ) = ( $1, $2 );
				$structure{$field} = $value;
				# A field with nothing after it may have a list on the lines under it.
				$list_field = $value eq '' ? $field : undef;
			} elsif ( defined($list_field) && $line =~ /\A\t\t(.*?)\s*\z/ ) {
				$structure{$list_field} = [] if ref( $structure{$list_field} ) ne 'ARRAY';
				push( @{ $structure{$list_field} }, $1 );
			}
		} ## end foreach my $line (@lines)
		push( @structures, \%structure );
	} ## end foreach my $block ( split( /^(?=Handle 0x)/m, $text...))

	return \@structures;
} ## end sub parse

=head2 memory_modules

Turns parsed type 17 structures into memory module items, skipping
empty slots. See L<System::InvAndConf::Memory::Inventory::Memory> for the fields.

    my $modules = memory_modules( parse($text) );

=cut

sub memory_modules {
	my ($structures) = @_;

	my @modules;
	foreach my $structure ( @{$structures} ) {
		next if $structure->{_type} ne 'Memory Device';
		# GB or GiB, as dmidecode 3.7 on gives it, both powers of 1024
		my $size = System::InvAndConf::Util::size_bytes( $structure->{Size} );
		next if !defined($size);
		# Speed looks like "3200 MT/s".
		my $speed;
		my $speed_text = $structure->{Speed} // '';
		if ( $speed_text =~ /\A([0-9]+)/ ) {
			$speed = $1;
		}
		push(
			@modules,
			{
				locator      => $structure->{Locator},
				bank_locator => $structure->{'Bank Locator'},
				size         => $size,
				type         => $structure->{Type},
				speed        => $speed,
				manufacturer => $structure->{Manufacturer},
				part_number  => $structure->{'Part Number'},
				serial       => $structure->{'Serial Number'},
				form_factor  => $structure->{'Form Factor'},
				raw          => {
					configured_speed => $structure->{'Configured Memory Speed'}
						// $structure->{'Configured Clock Speed'},
					rank        => $structure->{Rank},
					total_width => $structure->{'Total Width'},
					data_width  => $structure->{'Data Width'},
				},
			}
		);
	} ## end foreach my $structure ( @{$structures} )

	return \@modules;
} ## end sub memory_modules

=head2 processors

Turns parsed type 4 structures into CPU package items, skipping empty
sockets. Package IDs are assigned in the order found. See
L<System::InvAndConf::CPU::Inventory::CPUs> for the fields.

    my $cpus = processors( parse($text) );

=cut

sub processors {
	my ($structures) = @_;

	my @cpus;
	foreach my $structure ( @{$structures} ) {
		next if $structure->{_type} ne 'Processor Information';
		next if ( $structure->{Status} // '' ) =~ /Unpopulated/i;
		my $family;
		my $model;
		my $stepping;
		my $signature = $structure->{Signature} // '';
		if ( $signature =~ /Family\s+(\d+),\s*Model\s+(\d+),\s*Stepping\s+(\d+)/ ) {
			$family   = $1;
			$model    = $2;
			$stepping = $3;
		}
		my $max_mhz;
		my $max_speed = $structure->{'Max Speed'} // '';
		if ( $max_speed =~ /\A([0-9]+)\s*MHz/ ) {
			$max_mhz = $1;
		}
		# dmidecode does not give the microcode revision, so it is undef
		push(
			@cpus,
			{
				package_id   => scalar(@cpus),
				vendor       => $structure->{Manufacturer},
				model        => $structure->{Version},
				family       => $family,
				model_number => $model,
				stepping     => $stepping,
				cores        => $structure->{'Core Count'},
				threads      => $structure->{'Thread Count'},
				max_mhz      => $max_mhz,
				microcode    => undef,
				raw          => { socket => $structure->{'Socket Designation'} },
			}
		);
	} ## end foreach my $structure ( @{$structures} )

	return \@cpus;
} ## end sub processors

1;
