package System::InvAndConf::Packages::Inventory::Holds;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Type';

=head1 NAME

System::InvAndConf::Packages::Inventory::Holds - held and locked packages

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Packages::Inventory::Holds;

    my $held = System::InvAndConf::Packages::Inventory::Holds->collect;    # [ 'linux-image-amd64' ]

=head1 DESCRIPTION

Collects an array ref of the names of packages held back from upgrades
or locked, or undef if they can not be listed for the family or target.

- FreeBSD :: Locked packages, via C<pkg query>, for the host, a C<jail>,
or a C<root>.

- Debian :: C<apt-mark showhold> for the host, and the dpkg status file
for a root.

- RHEL :: dnf and yum versionlock entries, from their files, for the
host or a root.

- SUSE :: Package locks from C</etc/zypp/locks>, for the host or a root.

- Arch :: C<IgnorePkg> in pacman.conf, for the host or a root.

Alpine and Gentoo have no holds that can be listed, so give undef.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Packages::Inventory::Holds::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Packages::Inventory::Holds::backends::Linux>, which looks at
none, with L<System::InvAndConf::Packages::Inventory::Holds::backends::Linux::Debian>,
L<System::InvAndConf::Packages::Inventory::Holds::backends::Linux::RHEL>,
L<System::InvAndConf::Packages::Inventory::Holds::backends::Linux::SUSE>, and
L<System::InvAndConf::Packages::Inventory::Holds::backends::Linux::Arch>.

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Packages::Type/collect>.

=head2 inventory

Returns the held packages as the rows of an inventory, an array ref of
hash refs of C<name>, from what L</collect> gives, taking the same
options. Returns undef if they can not be told.

    my $holds = System::InvAndConf::Packages::Inventory::Holds->inventory;
    # [ { name => 'nginx' } ]

=cut

sub inventory {
	my ( $class, %opts ) = @_;

	my $names = $class->collect(%opts) // return undef;

	return [ map { { name => $_ } } @{$names} ];
}

=head2 parse_names

Splits output of a name a line into an array ref of names, without
blank lines. Returns undef if given undef.

    System::InvAndConf::Packages::Inventory::Holds->parse_names("curl\nopenssl\n");    # [ 'curl', 'openssl' ]

=cut

sub parse_names {
	my ( $class, $output ) = @_;

	return undef if !defined($output);

	my @names;
	foreach my $line ( split( /\n/, $output ) ) {
		$line =~ s/\A\s+//;
		$line =~ s/\s+\z//;
		next if $line eq '';
		push( @names, $line );
	}

	return \@names;
} ## end sub parse_names

1;
