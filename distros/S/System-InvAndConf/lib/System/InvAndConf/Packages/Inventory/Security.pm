package System::InvAndConf::Packages::Inventory::Security;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Type';
use System::InvAndConf::Area   qw();
use System::InvAndConf::Target qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Security - known vulnerabilities of installed packages

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Scanner names, as given to collect, to their modules under
# System::InvAndConf::Packages::Inventory::Security::scanners.
our %SCANNERS = ( trivy => 'Trivy' );

# The scanners used unless told otherwise.
our @DEFAULT_SCANNERS = ('trivy');

=head1 SYNOPSIS

    use System::InvAndConf::Packages::Inventory::Security;

    my $security = System::InvAndConf::Packages::Inventory::Security->collect( state_dir => '/var/db/myapp' );
    foreach my $vuln ( @{ $security->{items} } ) {
        print join( ' ', $vuln->{package}, $vuln->{vuln_id}, $vuln->{source} ), "\n";
    }

    # native only
    my $security = System::InvAndConf::Packages::Inventory::Security->collect( scanners => [] );

=head1 DESCRIPTION

Collects the known vulnerabilities of what is installed, from two kinds
of sources:

- native :: The OS's own way, picked by the target's family, such as
C<pkg audit> or C<debsecan>. See L</Backends>.

- scanners :: Tools that are not tied to an OS, under
C<System::InvAndConf::Packages::Inventory::Security::scanners>. Trivy is the default one, see
L<System::InvAndConf::Packages::Inventory::Security::scanners::Trivy>, and is only used if
installed. Scanners only look at the host here, as scanning a root or
image is done in batches, which the scanner modules do directly.

Without a native way to check OS packages, such as on Alpine or Debian
without debsecan, scanners check those too. Otherwise they only check
language packages, such as jars, Python and Node packages, and Go and
Rust binaries, which OS tools never see, unless C<scanner_os> is set,
in which case their OS package findings are merged with the native
ones by package and CVE, see L</merge>.

=head2 Vulnerabilities

Fields that are not known are undef.

- package, version :: The package and its installed version.

- vuln_id :: Such as a VuXML ID, a CVE, or an advisory such as
C<RHSA-2024:1234> or C<GLSA-202401-01>.

- cves :: The CVEs, comma separated.

- summary :: A one line description.

- url :: Where to read more.

- severity, fixed_version :: Where the source says, such as Trivy.

- source :: What found it, such as C<pkg audit> or C<debsecan,trivy>
when merged.

- target :: For language packages, the file they were found in.

=head2 Backends

The native sources, used for the host unless noted:

- FreeBSD :: L<System::InvAndConf::Packages::Inventory::Security::backends::FreeBSD>, C<pkg
audit>, also for a C<root> or C<jail>.

- Debian :: L<System::InvAndConf::Packages::Inventory::Security::backends::Linux::Debian>,
C<debsecan>.

- RHEL :: L<System::InvAndConf::Packages::Inventory::Security::backends::Linux::RHEL>, C<dnf
updateinfo>.

- SUSE :: L<System::InvAndConf::Packages::Inventory::Security::backends::Linux::SUSE>,
C<zypper list-patches>.

- Arch :: L<System::InvAndConf::Packages::Inventory::Security::backends::Linux::Arch>,
C<arch-audit>.

- Gentoo :: L<System::InvAndConf::Packages::Inventory::Security::backends::Linux::Gentoo>,
C<glsa-check>.

- Other Linux :: L<System::InvAndConf::Packages::Inventory::Security::backends::Linux>, none.

=head1 METHODS

=head2 collect

Returns a hash ref of the below, or undef if nothing could check, so
that is never mistaken for being clean.

- items :: Array ref of vulnerabilities.

- sources :: Array ref of what checked, such as C<[ 'debsecan', 'trivy' ]>.

- source :: Those joined by C<+>, such as C<debsecan+trivy>.

- db_time :: When the native source's database was last updated, as
seconds since the epoch, if known.

- scanners :: Hash ref of scanner names to hash refs of C<db_time> and
C<scanned_at>.

Takes:

- target :: See L<System::InvAndConf::Packages::Target>. Default :: the host

- installed :: Optional array ref of the target's packages, as from
L<System::InvAndConf::Packages::Inventory::Installed>, so they need not be listed again.
Default :: C<packages.installed> of C<collected>, the report so far, if
there

- unfixed :: If true, Debian and Arch also report vulnerabilities
without a fix out yet, which are many and can not be acted on. Ignored
for other families. Default :: 0

- scanners :: Array ref of the scanners to use, dying if one is not
known. Only used for the host, and only with C<state_dir>. Default ::
C<['trivy']>

- scanner_os :: If true, scanners check OS packages too where there is
a native tool, merged with its findings by package and CVE. Where there is none,
such as Alpine or Debian without debsecan, they check OS packages
anyway, as nothing else would. Default :: 0

- state_dir :: A directory, which must exist and be writable, where
scanners keep their last results between runs, as their scans run in
the background, such as Trivy's C<trivy.json>. Only used for the host.
Without it, scanners are not used and only the native tool's findings
are given.

- trivy :: Hash ref of options for Trivy, such as C<interval> and
C<server>, see
L<System::InvAndConf::Packages::Inventory::Security::scanners::Trivy/Options>.
C<state_dir> and C<os> are set from the options above.

    my $security = System::InvAndConf::Packages::Inventory::Security->collect(
        state_dir => '/var/db/myapp',
        trivy     => { server => 'http://trivy.example.org:4954' },
    );

=cut

sub collect {
	my ( $class, %opts ) = @_;

	$opts{installed} //= System::InvAndConf::Area::found( $opts{collected}, 'packages.installed' );
	my $target = System::InvAndConf::Target::normalize( $opts{target}, qw(root jail) );
	my $native = $class->SUPER::collect( %opts, target => $target );
	if ( defined($native) ) {
		foreach my $item ( @{ $native->{items} } ) {
			if ( !defined( $item->{source} ) ) {
				$item->{source} = $native->{source};
			}
		}
	}

	my @items;
	my @sources;
	if ( defined($native) ) {
		@items   = @{ $native->{items} };
		@sources = ( $native->{source} );
	}
	my %scanners;
	if ( System::InvAndConf::Target::is_host($target) && defined( $opts{state_dir} ) ) {
		foreach my $name ( @{ $opts{scanners} // \@DEFAULT_SCANNERS } ) {
			my $module = $SCANNERS{$name};
			die( 'unknown scanner ' . $name . "\n" ) if !defined($module);
			$module = 'System::InvAndConf::Packages::Inventory::Security::scanners::' . $module;
			my $file = $module . '.pm';
			$file =~ s{::}{/}g;
			require $file;
			my $os = 0;
			if ( !defined($native) || $opts{scanner_os} ) {
				$os = 1;
			}
			my %host_opts;
			if ( defined( $opts{$name} ) ) {
				%host_opts = %{ $opts{$name} };
			}
			$host_opts{state_dir} = $opts{state_dir};
			$host_opts{os}        = $os;
			my $scan = $module->host(%host_opts);
			next if !defined($scan);
			$scanners{$name} = { db_time => $scan->{db_time}, scanned_at => $scan->{scanned_at} };
			if ( defined($native) && $opts{scanner_os} ) {
				@items = @{ merge( \@items, $scan->{items}, $name ) };
			} else {
				push( @items, @{ $scan->{items} } );
			}
			push( @sources, $name );
		} ## end foreach my $name ( @{ $opts{scanners} // \@DEFAULT_SCANNERS...})
	} ## end if ( System::InvAndConf::Target::is_host($target...))
	return undef if !defined( $sources[0] );

	my %collected = (
		items    => \@items,
		sources  => \@sources,
		source   => join( '+', @sources ),
		db_time  => undef,
		scanners => \%scanners,
	);
	if ( defined($native) ) {
		$collected{db_time} = $native->{db_time};
	}

	return \%collected;
} ## end sub collect

=head1 FUNCTIONS

=head2 merge

Merges a scanner's OS package findings into native ones. A native
finding with a CVE the scanner also found for that package takes the
scanner's severity and fixed version, has the scanner added once to
C<source>, however many of its CVEs matched, and the scanner's copies
of those are dropped. The same CVE for another package is not a match,
so is kept. Findings only one found are kept as they are. Native
findings without CVEs, such as dnf advisories or GLSAs, can not be
matched, so are kept apart, as are language package findings, those
with a C<target>. Returns an array ref.

- native :: Array ref of native findings.

- found :: Array ref of the scanner's findings.

- scanner :: The scanner's name, such as C<trivy>.

    my $merged = merge( $native, $trivy, 'trivy' );

=cut

sub merge {
	my ( $native, $found, $scanner ) = @_;

	# the scanner's OS package findings, by package and CVE
	my %by_package_cve;
	foreach my $finding ( @{$found} ) {
		next if defined( $finding->{target} );
		next if !defined( $finding->{cves} );
		push( @{ $by_package_cve{ $finding->{package} // '' }{ $finding->{cves} } }, $finding );
	}

	my %taken;
	my @merged;
	foreach my $finding ( @{$native} ) {
		my %copy    = %{$finding};
		my $package = $finding->{package} // '';
		my $matched = 0;
		foreach my $cve ( split( /\s*,\s*/, $finding->{cves} // '' ) ) {
			my $matches = $by_package_cve{$package}{$cve};
			next if !defined($matches);
			$taken{$package}{$cve} = 1;
			$matched = 1;
			$copy{severity}      //= $matches->[0]{severity};
			$copy{fixed_version} //= $matches->[0]{fixed_version};
		}
		# the scanner named once, however many of its CVEs it also found
		if ( $matched && defined($scanner) ) {
			$copy{source} = join( ',', grep { defined($_) } $copy{source}, $scanner );
		}
		push( @merged, \%copy );
	} ## end foreach my $finding ( @{$native} )
	# scanner findings not merged into a native one are kept as is
	foreach my $finding ( @{$found} ) {
		my $keep = 0;
		if ( defined( $finding->{target} ) ) {
			$keep = 1;
		} elsif ( !defined( $finding->{cves} ) ) {
			$keep = 1;
		} elsif ( !$taken{ $finding->{package} // '' }{ $finding->{cves} } ) {
			$keep = 1;
		}
		next if !$keep;
		push( @merged, $finding );
	} ## end foreach my $finding ( @{$found} )

	return \@merged;
} ## end sub merge

1;
