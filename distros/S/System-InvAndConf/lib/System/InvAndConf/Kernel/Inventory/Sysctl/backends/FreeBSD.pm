package System::InvAndConf::Kernel::Inventory::Sysctl::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                       qw(-no_match_vars);
use System::InvAndConf::Util                      qw();
use System::InvAndConf::Kernel::Inventory::Sysctl qw();

=head1 NAME

System::InvAndConf::Kernel::Inventory::Sysctl::backends::FreeBSD - sysctls on FreeBSD, via sysctl

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# How many names are read per sysctl run.
our $CHUNK = 200;

=head1 SYNOPSIS

    my $sysctls = System::InvAndConf::Kernel::Inventory::Sysctl->collect( os => 'freebsd', names => ['kern.ipc.somaxconn'] );

=head1 DESCRIPTION

Runs C<sysctl -e -i> to read values, C<sysctl -aN> to list names, and
C<sysctl -aNW> and C<-aNT> to tell which can be set while running and
which are boot time tunables.

=head1 METHODS

=head2 conf_path

Returns C<$System::InvAndConf::Kernel::Inventory::Sysctl::FREEBSD_CONF>.

=cut

sub conf_path {
	return $System::InvAndConf::Kernel::Inventory::Sysctl::FREEBSD_CONF;
}

=head2 read_values

Takes an array ref of names. Returns a hash ref of those that exist to
their values, normalized.

=cut

sub read_values {
	my ( $class, $names ) = @_;

	my %values;
	my @names = @{$names};
	while ( defined( $names[0] ) ) {
		my @chunk  = splice( @names, 0, $CHUNK );
		my $output = System::InvAndConf::Util::run_command( 'sysctl', '-e', '-i', @chunk );
		next if !defined($output);
		my $found = parse_output( $output, \@chunk );
		foreach my $name ( keys( %{$found} ) ) {
			$values{$name} = $found->{$name};
		}
	}

	return \%values;
} ## end sub read_values

=head2 all_names

Returns an array ref of every name.

=cut

sub all_names {
	my ($class) = @_;

	my $output = System::InvAndConf::Util::run_command( 'sysctl', '-aN' ) // '';
	my @names;
	foreach my $name ( split( /\n/, $output ) ) {
		next if $name eq '';
		push( @names, $name );
	}

	return \@names;
} ## end sub all_names

=head2 writable

Takes an array ref of names. Returns a hash ref of those that can be set
while running.

=cut

sub writable {
	my ( $class, $names ) = @_;

	return _among( $names, '-aNW' );
}

=head2 tunable

Takes an array ref of names. Returns a hash ref of those that are boot
time tunables.

=cut

sub tunable {
	my ( $class, $names ) = @_;

	return _among( $names, '-aNT' );
}

=head1 FUNCTIONS

=head2 parse_output

Parses C<sysctl -e> output for the names asked for. A line starting
with one of them and C<=> starts its value, and other lines continue
the one before, for values with newlines. Returns a hash ref of names to
values, normalized.

    parse_output( "kern.ostype=FreeBSD\n", ['kern.ostype'] );    # { 'kern.ostype' => 'FreeBSD' }

=cut

sub parse_output {
	my ( $output, $names ) = @_;

	my %asked;
	foreach my $name ( @{$names} ) {
		$asked{$name} = 1;
	}
	my %values;
	my $current;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		if ( $line =~ /\A([^=]+)=(.*)\z/s ) {
			my $name  = $1;
			my $value = $2;
			if ( $asked{$name} ) {
				$current = $name;
				$values{$current} = $value;
				next;
			}
		}
		# not the start of an asked for name, so more of the value before
		$values{$current} .= "\n" . $line if defined($current);
	} ## end foreach my $line ( split( /\n/, $output // '' ))
	foreach my $name ( keys(%values) ) {
		$values{$name} = System::InvAndConf::Kernel::Inventory::Sysctl::normalize_value( $values{$name} );
	}

	return \%values;
} ## end sub parse_output

# _among
#
# Runs sysctl with flags listing names, and picks out those asked for.
#
# Args...
#   - names :: Array ref of names.
#   - flags :: The flags, such as '-aNW'.
#
# Returns a hash ref of the names among those listed.
#
# Example...
#   _among( ['kern.ipc.somaxconn'], '-aNW' );    # { 'kern.ipc.somaxconn' => 1 }
sub _among {
	my ( $names, $flags ) = @_;

	return {} if !defined( $names->[0] );
	my $output = System::InvAndConf::Util::run_command( 'sysctl', $flags ) // '';
	my %listed;
	foreach my $listed_name ( split( /\n/, $output ) ) {
		$listed{$listed_name} = 1;
	}
	my %among;
	foreach my $name ( @{$names} ) {
		if ( $listed{$name} ) {
			$among{$name} = 1;
		}
	}

	return \%among;
} ## end sub _among

1;
