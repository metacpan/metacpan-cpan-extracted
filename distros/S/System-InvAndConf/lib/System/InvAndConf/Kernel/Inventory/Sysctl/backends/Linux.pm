package System::InvAndConf::Kernel::Inventory::Sysctl::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                       qw(-no_match_vars);
use File::Find                                    ();
use File::Slurp                                   qw(read_file);
use System::InvAndConf::Util                      qw();
use System::InvAndConf::Kernel::Inventory::Sysctl qw();

=head1 NAME

System::InvAndConf::Kernel::Inventory::Sysctl::backends::Linux - sysctls on Linux, via /proc/sys

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    my $sysctls = System::InvAndConf::Kernel::Inventory::Sysctl->collect( os => 'linux', names => ['vm.swappiness'] );

=head1 DESCRIPTION

Reads C</proc/sys>, under C<$System::InvAndConf::Util::ROOT> for tests.
A name's parts are the path's dirs, a C<.> in a dir being C</> in the
name, as for C<sysctl>.

=head1 METHODS

=head2 conf_path

Returns the file values are kept in across reboots,
C</etc/sysctl.d/zz-NAME.conf>, NAME being
L<System::InvAndConf::Util/tool_name>.

=cut

sub conf_path {
	return
		$System::InvAndConf::Kernel::Inventory::Sysctl::LINUX_CONF_DIR . '/zz-'
		. System::InvAndConf::Util::tool_name() . '.conf';
}

=head2 read_values

Takes an array ref of names. Returns a hash ref of those that can be read
to their values, normalized.

=cut

sub read_values {
	my ( $class, $names ) = @_;

	my %values;
	foreach my $name ( @{$names} ) {
		my $path = name_path($name);
		next if !-f $path;
		my $value = read_file( $path, binmode => ':raw', err_mode => 'quiet' );
		next if !defined($value);
		$values{$name} = System::InvAndConf::Kernel::Inventory::Sysctl::normalize_value($value);
	}

	return \%values;
} ## end sub read_values

=head2 all_names

Returns an array ref of every name under C</proc/sys>.

=cut

sub all_names {
	my ($class) = @_;

	my $base = System::InvAndConf::Util::root_path('/proc/sys');
	my @names;
	return \@names if !-d $base;
	File::Find::find(
		{
			no_chdir => 1,
			wanted   => sub {
				return if -l $File::Find::name;
				return if !-f $File::Find::name;
				my $relative = substr( $File::Find::name, length($base) + 1 );
				# a . inside a path part, such as eth0.100, is / in the name
				my @name_parts;
				foreach my $path_part ( split( /\//, $relative ) ) {
					my $name_part = $path_part;
					$name_part =~ s{\.}{/}g;
					push( @name_parts, $name_part );
				}
				push( @names, join( '.', @name_parts ) );
			},
		},
		$base
	);

	return [ sort(@names) ];
} ## end sub all_names

=head2 writable

Takes an array ref of names. Returns a hash ref of those whose file has a
write bit.

=cut

sub writable {
	my ( $class, $names ) = @_;

	my %writable;
	foreach my $name ( @{$names} ) {
		my @stat = stat( name_path($name) );
		my $mode = $stat[2];
		next if !defined($mode);
		if ( $mode & oct('0222') ) {
			$writable{$name} = 1;
		}
	}

	return \%writable;
} ## end sub writable

=head2 tunable

Returns an empty hash ref, as Linux has no boot time tunables here.

=cut

sub tunable {
	return {};
}

=head1 FUNCTIONS

=head2 name_path

Returns the /proc/sys path of a name.

    name_path('net.ipv4.conf.eth0/100.rp_filter');    # '/proc/sys/net/ipv4/conf/eth0.100/rp_filter'

=cut

sub name_path {
	my ($name) = @_;

	# a / inside a name part, such as eth0/100, is . in the path
	my @path_parts;
	foreach my $name_part ( split( /\./, $name ) ) {
		my $path_part = $name_part;
		$path_part =~ s{/}{.}g;
		push( @path_parts, $path_part );
	}

	return System::InvAndConf::Util::root_path( '/proc/sys/' . join( '/', @path_parts ) );
} ## end sub name_path

1;
