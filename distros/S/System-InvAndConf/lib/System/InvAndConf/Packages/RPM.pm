package System::InvAndConf::Packages::RPM;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Packages::RPM - rpm package listing

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Packages::RPM;

    my $packages = System::InvAndConf::Packages::RPM::installed();

=head1 DESCRIPTION

RHEL and SUSE both keep their packages in rpm, so listing them is
shared by their backends of L<System::InvAndConf::Packages::Inventory::Installed>.

=head1 FUNCTIONS

=head2 installed

Lists the installed packages via C<rpm -qa>, under a root if given.
Returns an array ref of packages, as from L</parse_query>, or undef if
rpm fails.

    my $packages = installed('/proc/1234/root');

=cut

sub installed {
	my ($root) = @_;

	my @command = ('rpm');
	if ( defined($root) ) {
		push( @command, '--root', $root );
	}
	push( @command, '-qa', '--qf', '%{NAME}\t%{EPOCHNUM}:%{VERSION}-%{RELEASE}\t%{ARCH}\t%{SOURCERPM}\n' );

	return parse_query( System::InvAndConf::Util::run_command(@command) );
} ## end sub installed

=head2 parse_query

Parses C<rpm -qa> with the name, epoch:version-release, arch, and
source RPM, tab separated. An epoch of 0 is dropped, as are the
C<gpg-pubkey> entries. Returns an array ref of packages, or undef if given
undef.

    parse_query("openssl\t1:3.0.7-25.el9\tx86_64\topenssl-3.0.7-25.el9.src.rpm\n");
    # [ { name => 'openssl', version => '1:3.0.7-25.el9', arch => 'x86_64', origin => 'openssl', manager => 'rpm' } ]

=cut

sub parse_query {
	my ($output) = @_;

	return undef if !defined($output);

	my @packages;
	foreach my $line ( split( /\n/, $output ) ) {
		my ( $name, $version, $arch, $source ) = split( /\t/, $line );
		next if !defined($version) || $name eq 'gpg-pubkey';
		$version =~ s/\A0://;
		$source  =~ s/-[^-]+-[^-]+\.src\.rpm\z// if defined($source);
		push( @packages, { name => $name, version => $version, arch => $arch, origin => $source, manager => 'rpm' } );
	}

	return \@packages;
} ## end sub parse_query

1;
