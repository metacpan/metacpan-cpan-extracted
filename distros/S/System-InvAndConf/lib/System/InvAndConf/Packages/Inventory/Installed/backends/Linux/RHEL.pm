package System::InvAndConf::Packages::Inventory::Installed::backends::Linux::RHEL;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Installed::backends::Linux';
use System::InvAndConf::Util          qw();
use System::InvAndConf::Packages::RPM qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Installed::backends::Linux::RHEL - RHEL and derivatives installed packages

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C<rpm -qa>, with C<--root> under a root. See L<System::InvAndConf::Packages::RPM>.

rpm knows neither where a package came from nor why it was installed,
so one C<dnf repoquery --installed>, with C<--installroot> under a root,
adds the repo and the reason of each, matched to the rpm list by name,
version, and arch. Without dnf, as on a host with only yum, both are
undef.

=head1 METHODS

=head2 collect

Returns an array ref of packages, or undef if rpm fails.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $target = $opts{target} // {};

	my $packages = System::InvAndConf::Packages::RPM::installed( $target->{root} );
	return undef if !defined($packages);

	add_details( $packages, dnf_details( $target->{root} ) );

	return $packages;
} ## end sub collect

=head2 dnf_details

Runs C<dnf -q repoquery --installed> with the name, evr, arch,
C<from_repo>, and C<reason> of each package, tab separated, with
C<--installroot> under a root if given one. Returns a hash ref as from
L</parse_dnf_repoquery>, or undef if dnf is not installed or fails.

    my $details = dnf_details('/proc/1234/root');

=cut

sub dnf_details {
	my ($root) = @_;

	return undef if !defined( System::InvAndConf::Util::find_in_path('dnf') );

	my @command = ( 'dnf', '-q' );
	if ( defined($root) ) {
		push( @command, '--installroot=' . $root );
	}
	push( @command, 'repoquery', '--installed', '--queryformat',
		'%{name}\t%{evr}\t%{arch}\t%{from_repo}\t%{reason}\n' );

	return parse_dnf_repoquery( System::InvAndConf::Util::run_command(@command) );
} ## end sub dnf_details

=head2 parse_dnf_repoquery

Parses C<dnf repoquery> rows of name, evr, arch, C<from_repo>, and
C<reason>, tab separated. Returns a hash ref of C<name\tevr\tarch>, an
epoch of 0 dropped, to a hash ref of...

- repo :: The repo. dnf4 prefixes the repo it remembers with C<@>, so
that is taken off, leaving C<@commandline> for a local file as is.
Undef when dnf does not know, empty or C<@System>.

- automatic :: 1 for a reason of C<dependency> or C<weak-dependency>,
0 for C<user>, C<group>, or C<external user>, in any case or spelling,
and undef for any other, such as C<unknown>.

Returns undef if given undef.

    parse_dnf_repoquery("openssl\t1:3.0.7-25.el9\tx86_64\tbaseos\tdependency\n");
    # { "openssl\t1:3.0.7-25.el9\tx86_64" => { repo => 'baseos', automatic => 1 } }

=cut

sub parse_dnf_repoquery {
	my ($output) = @_;

	return undef if !defined($output);

	my %details;
	foreach my $line ( split( /\n/, $output ) ) {
		my ( $name, $evr, $arch, $from_repo, $reason ) = split( /\t/, $line );
		next if !defined($reason);
		$evr =~ s/\A0://;
		my $repo = $from_repo;
		if ( $repo eq '' || $repo eq '@System' ) {
			$repo = undef;
		} elsif ( $repo ne '@commandline' ) {
			$repo =~ s/\A\@//;
		}
		my $reason_words = lc($reason);
		$reason_words =~ s/[-_\s]+/ /g;
		my $automatic;
		if ( $reason_words =~ /\A(?:dependency|weak dependency)\z/ ) {
			$automatic = 1;
		} elsif ( $reason_words =~ /\A(?:user|group|external user)\z/ ) {
			$automatic = 0;
		}
		$details{ join( "\t", $name, $evr, $arch ) } = { repo => $repo, automatic => $automatic };
	} ## end foreach my $line ( split( /\n/, $output ) )

	return \%details;
} ## end sub parse_dnf_repoquery

=head2 add_details

Sets C<repo> and C<automatic> on each of an array ref of packages from
L<System::InvAndConf::Packages::RPM/parse_query>, from a hash ref as from
L</parse_dnf_repoquery>, matched by name, version, and arch. Both are
undef for a package with no match, and for all of them if given undef.
Returns nothing.

    add_details( $packages, { "openssl\t1:3.0.7-25.el9\tx86_64" => { repo => 'baseos', automatic => 1 } } );

=cut

sub add_details {
	my ( $packages, $details ) = @_;

	foreach my $package ( @{$packages} ) {
		my $version = $package->{version} // '';
		$version =~ s/\A0://;
		my $detail;
		if ( defined($details) ) {
			$detail = $details->{ join( "\t", $package->{name}, $version, $package->{arch} // '' ) };
		}
		$package->{repo}      = undef;
		$package->{automatic} = undef;
		if ( defined($detail) ) {
			$package->{repo}      = $detail->{repo};
			$package->{automatic} = $detail->{automatic};
		}
	} ## end foreach my $package ( @{$packages} )

	return;
} ## end sub add_details

1;
