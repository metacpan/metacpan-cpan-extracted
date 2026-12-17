package System::InvAndConf::Packages::Inventory::Updates::backends::Linux::Debian;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Updates::backends::Linux';
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Updates::backends::Linux::Debian - Debian and derivatives pending updates

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C<apt-get -s upgrade>, a simulated upgrade, with locking off so it works
alongside apt. Updates being phased in, which Ubuntu holds back until a
machine's turn, are counted too, via
C<APT::Get::Always-Include-Phased-Updates>, as they are pending all the
same.

=head1 METHODS

=head2 collect

Returns an array ref of pending updates, or undef if apt-get fails.

=cut

sub collect {
	return parse_apt_simulate(
		System::InvAndConf::Util::run_command(
			'apt-get', '-s', '-o', 'Debug::NoLocking=1', '-o', 'APT::Get::Always-Include-Phased-Updates=true',
			'upgrade'
		)
	);
}

=head2 parse_apt_simulate

Parses the C<Inst> lines of C<apt-get -s upgrade> into pending updates.
Returns undef if given undef.

    parse_apt_simulate("Inst openssl [3.0.13-1] (3.0.15-1 Debian:13.1/stable [amd64])\n");
    # [ { name => 'openssl', version => '3.0.13-1', new_version => '3.0.15-1' } ]

=cut

sub parse_apt_simulate {
	my ($output) = @_;

	return undef if !defined($output);

	my @updates;
	foreach my $line ( split( /\n/, $output ) ) {
		next if $line !~ /\AInst\s+(\S+)(?:\s+\[([^\]]+)\])?(?:\s+\((\S+))?/;
		my $name        = $1;
		my $version     = $2;
		my $new_version = $3;
		push( @updates, { name => $name, version => $version, new_version => $new_version } );
	}

	return \@updates;
} ## end sub parse_apt_simulate

1;
