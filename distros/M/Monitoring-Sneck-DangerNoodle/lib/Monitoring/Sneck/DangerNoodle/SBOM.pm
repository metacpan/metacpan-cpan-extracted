package Monitoring::Sneck::DangerNoodle::SBOM;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use JSON        ();
use POSIX       qw(strftime);
use Crypt::Misc qw(random_v4uuid);
use List::Util  qw(first);

=head1 NAME

Monitoring::Sneck::DangerNoodle::SBOM - CycloneDX and SPDX SBOMs from the stored packages

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::SBOM;

    my $instances = $client->call( 'package.export', { groups => ['web'] } )->{instances};
    my $bom = Monitoring::Sneck::DangerNoodle::SBOM::cyclonedx( [ $instances->[0] ] );
    my $all = Monitoring::Sneck::DangerNoodle::SBOM::spdx( $instances, combined => 1 );

=head1 DESCRIPTION

Builds SBOMs from the packages and vulnerabilities agents report, as
returned by the C<package.export> command of the management daemon.

Each instance is a device, containing its installed packages. Without
C<combined>, the document describes one instance. With it, the
document holds every instance given.

Package URLs use the type for the package manager, C<deb>, C<rpm>,
C<apk>, or C<alpm>, with the namespace worked out from the OS release,
such as C<debian>, C<ubuntu>, C<redhat>, C<rocky>, or C<opensuse>.
FreeBSD and Gentoo packages have no official type, so are
C<pkg:generic>, Gentoo's category being the namespace.

Licenses are not collected. They are C<NOASSERTION> in SPDX and left
out of CycloneDX.

=head2 CycloneDX

Version 1.6 JSON. Packages are C<library> components, with the arch,
origin, and package manager as C<dangernoodle:> properties. Each device
depends on its packages. Known vulnerabilities are in C<vulnerabilities>,
affecting the packages they were found in, matched by name or origin,
so a Debian source package affects each of its binary packages. Language
packages Trivy found are added as components of their own, with the file
they were found in as C<dangernoodle:target>.

=head2 SPDX

Version 2.3 JSON. The document C<DESCRIBES> each device, which
C<CONTAINS> its packages. SPDX 2.3 has no place for vulnerabilities
beyond references, so each is a C<SECURITY> C<advisory> reference on
the packages it affects, with the ID, severity, and fixed version in its
comment.

=head2 Vulnerability Exceptions

Findings a vulnerability exception covers, those with C<exception_state>
set, as C<package.export> returns them, get a CycloneDX C<analysis>,
making the document a VEX for them. C<accepted> is the state
C<exploitable> with the response C<will_not_fix>, and C<not_affected> is
the state C<not_affected> with any justification. The description,
ticket, and expiry are the detail. In SPDX, they are added to the
advisory comment. See L<Monitoring::Sneck::DangerNoodle::VulnExceptions>.

=head1 FUNCTIONS

=head2 cyclonedx

Returns a CycloneDX document as a hash ref, ready to encode as JSON.

The first arg is an array ref of instance hash refs, as from
C<package.export>, each with C<full_name>, C<packages>, and
C<vulnerabilities>, and optionally C<hostname>, C<os>, C<os_release>,
C<kernel>, C<arch>, and C<collected_at>.

- combined :: If true, the document holds every instance. Otherwise
only the first is used.

- name :: Name of a combined document. Default :: dangernoodle

    my $bom = cyclonedx( [$instance] );

=cut

sub cyclonedx {
	my ( $instances, %opts ) = @_;

	my @wanted;
	if ( $opts{combined} ) {
		@wanted = @{$instances};
	} elsif ( defined( $instances->[0] ) ) {
		push( @wanted, $instances->[0] );
	}

	my ( @devices, @dependencies, @vulnerabilities );
	foreach my $instance (@wanted) {
		my $device_ref = $instance->{full_name};
		my %packages   = _package_components($instance);
		my @components;
		foreach my $package_ref ( sort( keys(%packages) ) ) {
			push( @components, $packages{$package_ref}{component} );
		}

		foreach my $vuln ( @{ $instance->{vulnerabilities} // [] } ) {
			my @affected = _affected( \%packages, $vuln );
			if ( !defined( $affected[0] ) ) {
				my $extra = _vuln_component( $instance, $vuln );
				if ( !defined( $packages{ $extra->{'bom-ref'} } ) ) {
					$packages{ $extra->{'bom-ref'} } = { component => $extra };
					push( @components, $extra );
				}
				@affected = ( $extra->{'bom-ref'} );
			}
			push( @vulnerabilities, _cyclonedx_vulnerability( $instance, $vuln, \@affected ) );
		} ## end foreach my $vuln ( @{ $instance->{vulnerabilities...}})

		push(
			@devices,
			{
				type       => 'device',
				'bom-ref'  => $device_ref,
				name       => $instance->{full_name},
				properties => _device_properties($instance),
				components => \@components,
			}
		);
		push( @dependencies, { ref => $device_ref, dependsOn => [ map { $_->{'bom-ref'} } @components ] } );
	} ## end foreach my $instance (@wanted)

	my %bom = (
		bomFormat    => 'CycloneDX',
		specVersion  => '1.6',
		serialNumber => 'urn:uuid:' . random_v4uuid(),
		version      => 1,
		metadata     => {
			timestamp => _timestamp(),
			tools     => { components => [ { type => 'application', name => 'DangerNoodle', version => $VERSION } ] },
		},
		dependencies    => \@dependencies,
		vulnerabilities => \@vulnerabilities,
	);
	if ( $opts{combined} ) {
		$bom{metadata}{component}
			= { type => 'application', 'bom-ref' => 'dangernoodle', name => $opts{name} // 'dangernoodle' };
		$bom{components} = \@devices;
	} elsif ( defined( $devices[0] ) ) {
		my %device = %{ $devices[0] };
		$bom{components} = delete( $device{components} );
		$bom{metadata}{component} = \%device;
	} else {
		$bom{components} = [];
	}

	return \%bom;
} ## end sub cyclonedx

=head2 spdx

Returns an SPDX 2.3 document as a hash ref, ready to encode as JSON.
Takes the same args as L</cyclonedx>.

    my $doc = spdx( $instances, combined => 1 );

=cut

sub spdx {
	my ( $instances, %opts ) = @_;

	my @wanted;
	my $name;
	if ( $opts{combined} ) {
		@wanted = @{$instances};
		$name   = $opts{name} // 'dangernoodle';
	} else {
		if ( defined( $instances->[0] ) ) {
			push( @wanted, $instances->[0] );
		}
		$name = $wanted[0]{full_name} // 'dangernoodle';
	}

	my ( @packages, @relationships );
	my $instance_number = 0;
	foreach my $instance (@wanted) {
		$instance_number++;
		my $device_id      = 'SPDXRef-Instance-' . $instance_number;
		my %device_package = (
			SPDXID                => $device_id,
			name                  => $instance->{full_name},
			primaryPackagePurpose => 'DEVICE',
			downloadLocation      => 'NOASSERTION',
			filesAnalyzed         => JSON::false(),
			licenseConcluded      => 'NOASSERTION',
			licenseDeclared       => 'NOASSERTION',
			copyrightText         => 'NOASSERTION',
		);
		if ( defined( $instance->{os_release} ) ) {
			$device_package{comment} = $instance->{os_release};
		}
		push( @packages, \%device_package );
		push(
			@relationships,
			{
				spdxElementId      => 'SPDXRef-DOCUMENT',
				relationshipType   => 'DESCRIBES',
				relatedSpdxElement => $device_id
			}
		);

		my %packages = _package_components($instance);
		foreach my $vuln ( @{ $instance->{vulnerabilities} // [] } ) {
			my @affected = _affected( \%packages, $vuln );
			if ( !defined( $affected[0] ) ) {
				my $extra = _vuln_component( $instance, $vuln );
				$packages{ $extra->{'bom-ref'} } //= { component => $extra, package => {} };
				@affected = ( $extra->{'bom-ref'} );
			}
			foreach my $affected_ref (@affected) {
				push( @{ $packages{$affected_ref}{security} }, _spdx_advisory($vuln) );
			}
		} ## end foreach my $vuln ( @{ $instance->{vulnerabilities...}})

		my $package_number = 0;
		foreach my $ref ( sort( keys(%packages) ) ) {
			$package_number++;
			my $component    = $packages{$ref}{component};
			my $package_id   = 'SPDXRef-Package-' . $instance_number . '-' . $package_number;
			my %spdx_package = (
				SPDXID           => $package_id,
				name             => $component->{name},
				downloadLocation => 'NOASSERTION',
				filesAnalyzed    => JSON::false(),
				licenseConcluded => 'NOASSERTION',
				licenseDeclared  => 'NOASSERTION',
				copyrightText    => 'NOASSERTION',
				externalRefs     => [
					{
						referenceCategory => 'PACKAGE-MANAGER',
						referenceType     => 'purl',
						referenceLocator  => $component->{purl}
					},
					@{ $packages{$ref}{security} // [] },
				],
			);
			if ( defined( $component->{version} ) ) {
				$spdx_package{versionInfo} = $component->{version};
			}
			push( @packages, \%spdx_package );
			push( @relationships,
				{ spdxElementId => $device_id, relationshipType => 'CONTAINS', relatedSpdxElement => $package_id }
			);
		} ## end foreach my $ref ( sort( keys(%packages) ) )
	} ## end foreach my $instance (@wanted)

	return {
		spdxVersion       => 'SPDX-2.3',
		dataLicense       => 'CC0-1.0',
		SPDXID            => 'SPDXRef-DOCUMENT',
		name              => $name,
		documentNamespace => 'urn:uuid:' . random_v4uuid(),
		creationInfo      => { created => _timestamp(), creators => [ 'Tool: DangerNoodle-' . $VERSION ] },
		packages          => \@packages,
		relationships     => \@relationships,
	};
} ## end sub spdx

=head2 purl

Returns the package URL of a package. Takes the package hash ref, with
C<name>, C<version>, C<arch>, C<origin>, and C<manager>, and the
instance hash ref, for its C<os_release>.

    my $purl = purl( { name => 'libssl3', version => '3.5.1-1', arch => 'amd64', origin => 'openssl', manager => 'dpkg' },
        { os_release => 'Debian GNU/Linux 13 (trixie)' } );
    # pkg:deb/debian/libssl3@3.5.1-1?arch=amd64&upstream=openssl

=cut

sub purl {
	my ( $package, $instance ) = @_;

	my $manager = $package->{manager} // '';
	my $name    = $package->{name}    // 'unknown';
	my $version = $package->{version};
	my %qualifiers;
	if ( defined( $package->{arch} ) && $package->{arch} ne '' ) {
		$qualifiers{arch} = $package->{arch};
	}

	my ( $type, $namespace );
	if ( $manager eq 'dpkg' ) {
		$type      = 'deb';
		$namespace = distro_namespace( $instance->{os_release}, 'debian' );
		my $origin = $package->{origin};
		if ( defined($origin) && $origin ne '' && $origin ne $name ) {
			$qualifiers{upstream} = $origin;
		}
	} elsif ( $manager eq 'rpm' ) {
		$type      = 'rpm';
		$namespace = distro_namespace( $instance->{os_release}, 'redhat' );
		if ( defined($version) && $version =~ /\A([0-9]+):(.+)\z/ ) {
			my $epoch        = $1;
			my $bare_version = $2;
			$version = $bare_version;
			if ( $epoch ne '0' ) {
				$qualifiers{epoch} = $epoch;
			}
		}
	} elsif ( $manager eq 'apk' ) {
		$type      = 'apk';
		$namespace = distro_namespace( $instance->{os_release}, 'alpine' );
	} elsif ( $manager eq 'pacman' ) {
		$type      = 'alpm';
		$namespace = distro_namespace( $instance->{os_release}, 'arch' );
	} else {
		$type = 'generic';
		# Gentoo names are category/name.
		if ( $manager eq 'portage' && $name =~ m{\A([^/]+)/(.+)\z} ) {
			my $category     = $1;
			my $package_name = $2;
			$namespace = $category;
			$name      = $package_name;
		}
	} ## end else [ if ( $manager eq 'dpkg' ) ]

	my $purl = 'pkg:' . $type . '/';
	if ( defined($namespace) ) {
		$purl .= _purl_encode($namespace) . '/';
	}
	$purl .= _purl_encode($name);
	if ( defined($version) && $version ne '' ) {
		$purl .= '@' . _purl_encode($version);
	}
	if (%qualifiers) {
		my @qualifier_pairs;
		foreach my $qualifier ( sort( keys(%qualifiers) ) ) {
			push( @qualifier_pairs, $qualifier . '=' . _purl_encode( $qualifiers{$qualifier} ) );
		}
		$purl .= '?' . join( '&', @qualifier_pairs );
	}

	return $purl;
} ## end sub purl

=head2 distro_namespace

Works out the package URL namespace from an OS release, as stored in the
inventory, which is C<PRETTY_NAME> from C</etc/os-release> on Linux.
Takes the OS release and the namespace to fall back to. Returns the
namespace, such as C<debian>, C<ubuntu>, C<redhat>, C<rocky>,
C<almalinux>, C<fedora>, C<centos>, C<opensuse>, C<suse>, C<amazon>,
C<oracle>, C<alpine>, or C<arch>, otherwise the first word lower
cased, or the fallback if there is no OS release.

    my $namespace = distro_namespace( 'Rocky Linux 9.4 (Blue Onyx)', 'redhat' );    # rocky

=cut

sub distro_namespace {
	my ( $os_release, $fallback ) = @_;

	if ( !defined($os_release) || $os_release !~ /\S/ ) {
		return $fallback;
	}

	my @known = (
		[ qr/\ARed Hat/i,    'redhat' ],
		[ qr/\Aopensuse/i,   'opensuse' ],
		[ qr/\ASUSE|\ASLE/i, 'suse' ],
		[ qr/\AAmazon/i,     'amazon' ],
		[ qr/\AOracle/i,     'oracle' ],
		[ qr/\AArch Linux/i, 'arch' ],
		[ qr/\AAlpine/i,     'alpine' ],
		[ qr/\ADebian/i,     'debian' ],
		[ qr/\AUbuntu/i,     'ubuntu' ],
		[ qr/\AFedora/i,     'fedora' ],
		[ qr/\ACentOS/i,     'centos' ],
		[ qr/\ARocky/i,      'rocky' ],
		[ qr/\AAlmaLinux/i,  'almalinux' ],
	);
	foreach my $known (@known) {
		return $known->[1] if $os_release =~ $known->[0];
	}
	my ($word) = $os_release =~ /\A\s*([A-Za-z0-9]+)/;

	return lc($word) if defined($word);
	return $fallback;
} ## end sub distro_namespace

# _package_components
#
# Builds the CycloneDX components of a instance's packages, also used
# for SPDX, keyed by bom-ref.
#
# Args...
#   - instance :: Instance hash ref, as from package.export.
#
# Returns a hash of bom-refs to hash refs with component, the component
# hash ref, and package, the package row it came from. bom-refs are the
# full name, a /, and the purl, unique across a combined document.
#
# Example...
#   my %packages = _package_components($instance);
#   # ( 'www:web:web-01/pkg:deb/debian/zlib1g@...' => { component => {...}, package => {...} } )
sub _package_components {
	my ($instance) = @_;

	my %packages;
	foreach my $package ( @{ $instance->{packages} // [] } ) {
		my $purl = purl( $package, $instance );
		my $ref  = $instance->{full_name} . '/' . $purl;
		next if exists( $packages{$ref} );
		my @properties;
		foreach my $property (qw(arch origin manager)) {
			if ( !defined( $package->{$property} ) || $package->{$property} eq '' ) {
				next;
			}
			push( @properties, { name => 'dangernoodle:' . $property, value => $package->{$property} } );
		}
		my %component = (
			type       => 'library',
			'bom-ref'  => $ref,
			name       => $package->{name} // 'unknown',
			purl       => $purl,
			properties => \@properties,
		);
		if ( defined( $package->{version} ) ) {
			$component{version} = $package->{version};
		}
		$packages{$ref} = {
			package   => $package,
			component => \%component,
		};
	} ## end foreach my $package ( @{ $instance->{packages} ...})

	return %packages;
} ## end sub _package_components

# _affected
#
# Finds the packages a vulnerability was found in. Language packages,
# those with a target, are never matched, as they are not in the
# packages. Others match by name or origin, so a vulnerability debsecan
# reports against a source package affects each of its binaries.
#
# Args...
#   - packages :: Hash ref from _package_components.
#   - vuln :: Vulnerability row hash ref, with package and target.
#
# Returns a sorted list of the bom-refs affected, empty if none matched.
#
# Example...
#   my @refs = _affected( \%packages, { package => 'openssl', target => undef } );
sub _affected {
	my ( $packages, $vuln ) = @_;

	if ( defined( $vuln->{target} ) || !defined( $vuln->{package} ) ) {
		return ();
	}

	my @refs;
	foreach my $package_ref ( keys( %{$packages} ) ) {
		my $package = $packages->{$package_ref}{package};
		my $name    = $package->{name}   // '';
		my $origin  = $package->{origin} // '';
		if ( $name eq $vuln->{package} || $origin eq $vuln->{package} ) {
			push( @refs, $package_ref );
		}
	}

	return sort(@refs);
} ## end sub _affected

# _vuln_component
#
# Builds a component for a vulnerability matching no package, such as a
# language package Trivy found, so it has something to affect.
#
# Args...
#   - instance :: Instance hash ref.
#   - vuln :: Vulnerability row hash ref, with package, version, and
#     target.
#
# Returns a component hash ref, with a pkg:generic purl and target as a
# property if set.
#
# Example...
#   my $component = _vuln_component( $instance, { package => 'log4j-core', version => '2.14.1', target => '/opt/app.jar' } );
sub _vuln_component {
	my ( $instance, $vuln ) = @_;

	my $purl = 'pkg:generic/' . _purl_encode( $vuln->{package} // 'unknown' );
	if ( defined( $vuln->{version} ) ) {
		$purl .= '@' . _purl_encode( $vuln->{version} );
	}
	my $ref = $instance->{full_name} . '/' . $purl;
	if ( defined( $vuln->{target} ) ) {
		$ref .= '#' . $vuln->{target};
	}

	my @properties;
	if ( defined( $vuln->{target} ) ) {
		push( @properties, { name => 'dangernoodle:target', value => $vuln->{target} } );
	}
	push( @properties, { name => 'dangernoodle:source', value => $vuln->{source} // 'unknown' } );

	my %component = (
		type       => 'library',
		'bom-ref'  => $ref,
		name       => $vuln->{package} // 'unknown',
		purl       => $purl,
		properties => \@properties,
	);
	if ( defined( $vuln->{version} ) ) {
		$component{version} = $vuln->{version};
	}

	return \%component;
} ## end sub _vuln_component

# _cyclonedx_vulnerability
#
# Builds a CycloneDX vulnerability from a vulnerability row.
#
# Args...
#   - instance :: Instance hash ref, for the bom-ref.
#   - vuln :: Vulnerability row hash ref, with vuln_id, cves, summary,
#     url, severity, fixed_version, source, package, and target.
#   - affected :: Array ref of the bom-refs it affects.
#
# Returns a hash ref. CVEs other than the ID itself become references,
# the severity a rating, unknown if not one CycloneDX takes, and a fixed version the recommendation.
#
# Example...
#   _cyclonedx_vulnerability( $instance, { vuln_id => 'CVE-2024-1', severity => 'high' }, [$ref] );
sub _cyclonedx_vulnerability {
	my ( $instance, $vuln, $affected ) = @_;

	my $id   = $vuln->{vuln_id} // 'unknown';
	my @cves = grep { $_ ne '' && $_ ne $id } split( /\s*,\s*/, $vuln->{cves} // '' );
	# CycloneDX only takes these.
	my $severity = lc( $vuln->{severity} // 'unknown' );
	$severity = 'unknown' if $severity !~ /\A(?:critical|high|medium|low|info|none|unknown)\z/;

	my @affects;
	foreach my $affected_ref ( @{$affected} ) {
		push( @affects, { ref => $affected_ref } );
	}
	my %vulnerability = (
		'bom-ref' =>
			join( '/', $instance->{full_name}, 'vuln', $id, $vuln->{package} // '', $vuln->{target} // '' ),
		id      => $id,
		ratings => [ { severity => $severity } ],
		affects => \@affects,
	);
	if ( defined( $vuln->{source} ) ) {
		$vulnerability{source} = { name => $vuln->{source} };
	}
	if (@cves) {
		my @references;
		foreach my $cve (@cves) {
			push(
				@references,
				{
					id     => $cve,
					source => { name => 'NVD', url => 'https://nvd.nist.gov/vuln/detail/' . $cve }
				}
			);
		}
		$vulnerability{references} = \@references;
	} ## end if (@cves)
	if ( defined( $vuln->{summary} ) ) {
		$vulnerability{description} = $vuln->{summary};
	}
	if ( defined( $vuln->{url} ) ) {
		$vulnerability{advisories} = [ { url => $vuln->{url} } ];
	}
	if ( defined( $vuln->{fixed_version} ) ) {
		$vulnerability{recommendation} = 'Upgrade to ' . $vuln->{fixed_version} . ' or later.';
	}
	if ( defined( $vuln->{exception_state} ) ) {
		$vulnerability{analysis} = _cyclonedx_analysis($vuln);
	}

	return \%vulnerability;
} ## end sub _cyclonedx_vulnerability

# _cyclonedx_analysis
#
# Builds the CycloneDX analysis of a finding a vulnerability exception
# covers, making the document a VEX for it.
#
# Args...
#   - vuln :: Vulnerability row hash ref, with exception_state, accepted
#     or not_affected, and exception_justification,
#     exception_description, exception_ticket_id, and exception_until.
#
# Returns a hash ref. accepted is state exploitable with the response
# will_not_fix, and not_affected is state not_affected with any
# justification. The detail is the description, ticket, and expiry.
#
# Example...
#   _cyclonedx_analysis( { exception_state => 'not_affected', exception_justification => 'code_not_reachable',
#       exception_description => 'no listener', exception_until => '2027-01-01 00:00:00+00' } );
#   # { state => 'not_affected', justification => 'code_not_reachable',
#   #   detail => 'no listener; until 2027-01-01 00:00:00+00' }
sub _cyclonedx_analysis {
	my ($vuln) = @_;

	my $accepted = $vuln->{exception_state} eq 'accepted';

	my %analysis = (
		state  => 'not_affected',
		detail => _exception_detail($vuln),
	);
	if ($accepted) {
		$analysis{state}    = 'exploitable';
		$analysis{response} = ['will_not_fix'];
	} elsif ( defined( $vuln->{exception_justification} ) ) {
		$analysis{justification} = $vuln->{exception_justification};
	}

	return \%analysis;
} ## end sub _cyclonedx_analysis

# _exception_detail
#
# Describes the vulnerability exception covering a finding.
#
# Args...
#   - vuln :: Vulnerability row hash ref with the exception fields.
#
# Returns the description, then the ticket and expiry if known, joined
# by "; ".
#
# Example...
#   _exception_detail( { exception_description => 'no listener', exception_ticket_id => 'OPS-1' } );
#   # 'no listener; ticket OPS-1'
sub _exception_detail {
	my ($vuln) = @_;

	my @parts = ( $vuln->{exception_description} // '' );
	if ( defined( $vuln->{exception_ticket_id} ) ) {
		push( @parts, 'ticket ' . $vuln->{exception_ticket_id} );
	}
	if ( defined( $vuln->{exception_until} ) ) {
		push( @parts, 'until ' . $vuln->{exception_until} );
	}

	return join( '; ', @parts );
} ## end sub _exception_detail

# _spdx_advisory
#
# Builds a SPDX SECURITY advisory external reference for a vulnerability.
#
# Args...
#   - vuln :: Vulnerability row hash ref.
#
# Returns a hash ref. The locator is its URL, or the NVD page of its
# first CVE, and the comment holds its ID, severity, and fixed version.
#
# Example...
#   _spdx_advisory( { vuln_id => 'CVE-2024-1', severity => 'high', fixed_version => '1.2' } );
#   # { referenceCategory => 'SECURITY', referenceType => 'advisory',
#   #   referenceLocator => 'https://nvd.nist.gov/vuln/detail/CVE-2024-1', comment => 'CVE-2024-1, high, fixed in 1.2' }
sub _spdx_advisory {
	my ($vuln) = @_;

	my $id             = $vuln->{vuln_id} // 'unknown';
	my @cve_candidates = ( $id, split( /\s*,\s*/, $vuln->{cves} // '' ) );
	my $cve            = first { /\ACVE-/i } @cve_candidates;
	my $locator;
	if ( defined( $vuln->{url} ) ) {
		$locator = $vuln->{url};
	} elsif ( defined($cve) ) {
		$locator = 'https://nvd.nist.gov/vuln/detail/' . $cve;
	} else {
		$locator = 'NOASSERTION';
	}

	my @comment_parts = ( $id, $vuln->{severity} // 'unknown' );
	if ( defined( $vuln->{fixed_version} ) ) {
		push( @comment_parts, 'fixed in ' . $vuln->{fixed_version} );
	}
	if ( defined( $vuln->{exception_state} ) ) {
		my $exception_label = 'not affected: ';
		if ( $vuln->{exception_state} eq 'accepted' ) {
			$exception_label = 'accepted: ';
		}
		push( @comment_parts, $exception_label . _exception_detail($vuln) );
	}

	return {
		referenceCategory => 'SECURITY',
		referenceType     => 'advisory',
		referenceLocator  => $locator,
		comment           => join( ', ', @comment_parts ),
	};
} ## end sub _spdx_advisory

# _device_properties
#
# Builds the CycloneDX properties of an instance from its inventory.
#
# Args...
#   - instance :: Instance hash ref.
#
# Returns an array ref of name and value hash refs, for those of
# hostname, os, os_release, kernel, arch, and collected_at that are set.
#
# Example...
#   _device_properties( { hostname => 'web-01', os => 'linux' } );
#   # [ { name => 'dangernoodle:hostname', value => 'web-01' }, { name => 'dangernoodle:os', value => 'linux' } ]
sub _device_properties {
	my ($instance) = @_;

	my @properties;
	foreach my $property (qw(hostname os os_release kernel arch collected_at)) {
		if ( !defined( $instance->{$property} ) || $instance->{$property} eq '' ) {
			next;
		}
		push( @properties, { name => 'dangernoodle:' . $property, value => $instance->{$property} } );
	}

	return \@properties;
} ## end sub _device_properties

# _purl_encode
#
# Percent encodes a package URL component, leaving letters, digits, and
# . - _ ~ alone.
#
# Args...
#   - text :: The name, namespace, version, or qualifier value.
#
# Returns the encoded text.
#
# Example...
#   _purl_encode('libstdc++6');
#   # 'libstdc%2B%2B6'
sub _purl_encode {
	my ($text) = @_;

	my $encoded = $text;
	utf8::encode($encoded) if utf8::is_utf8($encoded);
	$encoded =~ s/([^A-Za-z0-9.\-_~])/sprintf( '%%%02X', ord($1) )/ge;

	return $encoded;
}

# _timestamp
#
# The current time for a document.
#
# Args...
#   None.
#
# Returns the time in UTC as ISO 8601, such as 2026-10-24T12:00:00Z.
#
# Example...
#   my $now = _timestamp();
sub _timestamp {
	return strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime() );
}

1;
