package Monitoring::Sneck::DangerNoodle::App::Command::package;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English     qw(-no_match_vars);
use File::Slurp qw(write_file);
use JSON        ();
use Monitoring::Sneck::DangerNoodle::App -command;

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Command::package - find installed packages across instances

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    dangernoodle package list [-n <name>] [--version <version>] [--updates] [-r]
        [--oslvm <kind/name>] [--image <image>] [--host|--no-host] [<instance filter>]
    dangernoodle package summary [-n <name>] [--version <version>] [--updates]
        [--oslvm <kind/name>] [--image <image>] [--host|--no-host] [<instance filter>]
    dangernoodle package export --format <cyclonedx|spdx> [-o <file|dir>] [--combined] [<instance filter>]

=head1 DESCRIPTION

Shows the packages agents report as installed, from pkg on FreeBSD,
dpkg, rpm, or pacman on Linux, or the Portage database on Gentoo.

-n takes package name patterns, more than once or comma separated.
--version is a pattern, such as C<3.0.*>, or a comparison, such as
C<< '<3.0.14' >> or C<< '>=1.1.1' >>. Comparisons work the way dpkg's do,
which is right for nearly all versions but not exact for all. If the
comparison gives no epoch, the package's is ignored, so C<< <3.0.14 >>
matches pkg's C<3.0.13,1>.

list shows each instance's matching packages, -r including ones since
removed. summary counts how many instances have each version, and how
many OSLVMs.

The update_version column is the version a pending update would bring,
as the instance's package database last knew. It is empty if none is
pending, or if pending updates cannot be determined, such as in
containers, which JSON output tells apart as C<""> and null.
--updates shows only packages with an update pending.

    dangernoodle package list --updates -n openssl

Packages inside an instance's OSLVMs, such as jails, are included, with
the OSLVM's C<kind/name> in the oslvm column. --oslvm takes patterns for
it, showing only packages inside matching OSLVMs, and --host shows only
the host's own, --no-host only those inside OSLVMs.
Packages in Docker and Podman containers come from their image, shown
in the image column, and --image takes patterns for it.

The instance filter is the same as for C<instance list>.

    dangernoodle package summary -n openssl
    dangernoodle package list -n openssl --version '<3.0.14' -O freebsd

export writes an SBOM of the installed packages and their known
vulnerabilities, as CycloneDX 1.6 or SPDX 2.3 JSON. See
L<Monitoring::Sneck::DangerNoodle::SBOM> for what is in them. -n,
--version, -r, --updates, --oslvm, --image, and --host are not
accepted, as it is always everything installed on the host itself,
leaving out OSLVMs.
Instances whose agent has not reported packages are left out.

With one instance matching, it goes to standard output or the -o file.
With more, -o must be a dir, which gets one file per instance named by
its full name, such as C<www:web:web-01.cdx.json>. --combined puts
every instance in one document instead, to standard output or the -o
file.

    dangernoodle package export --format cyclonedx -i web-01 > web-01.cdx.json
    dangernoodle package export --format spdx -g web -o /var/tmp/sboms
    dangernoodle package export --format cyclonedx -O freebsd --combined -o freebsd.cdx.json

=cut

sub abstract { return 'find installed packages across instances' }

sub usage_desc { return '%c package <list|summary|export> %o' }

sub opt_spec {
	my ($class) = @_;

	return (
		[ 'name|n=s@',  'package name patterns' ],
		[ 'version=s',  'version pattern or comparison, such as <3.0.14' ],
		[ 'removed|r',  'include packages no longer installed, for list' ],
		[ 'updates',    'only packages with a update pending' ],
		[ 'oslvm=s@',   'OSLVM patterns, as kind/name such as jail/www, only those inside matching OSLVMs' ],
		[ 'image=s@',   'patterns for the image of the Docker or Podman container they are in' ],
		[ 'host!',      'only the host\'s own, or with --no-host, only those inside OSLVMs' ],
		[ 'format=s',   'cyclonedx or spdx, for export' ],
		[ 'output|o=s', 'file, or dir for one file per instance, for export' ],
		[ 'combined',   'one document for every instance, for export' ],
		$class->filter_opt_spec,
	);
} ## end sub opt_spec

sub actions {
	return {
		list    => 'action_list',
		summary => 'action_summary',
		export  => 'action_export',
	};
}

# See option_actions in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_actions {
	my %option_actions = ( removed => ['list'] );
	foreach my $option (qw(name version oslvm host image updates)) {
		$option_actions{$option} = [ 'list', 'summary' ];
	}
	foreach my $option (qw(format output combined)) {
		$option_actions{$option} = ['export'];
	}

	return \%option_actions;
} ## end sub option_actions

# See option_values in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_values {
	return { format => [ 'cyclonedx', 'spdx' ] };
}

# _args
#
# Builds the args for package.list and package.summary.
#
# Args...
#   - opt :: The options.
#
# Returns a hash ref of the instance filter, names, version, removed,
# updates, oslvms, images, and host.
#
# Example...
#   $self->_args($opt);
sub _args {
	my ( $self, $opt ) = @_;

	my %args = %{ $self->instance_filter($opt) };
	$args{names}   = $self->split_list( $opt->{name} )  if defined( $opt->{name} );
	$args{version} = $opt->{version}                    if defined( $opt->{version} );
	$args{removed} = JSON::true()                       if $opt->{removed};
	$args{updates} = JSON::true()                       if $opt->{updates};
	$args{oslvms}  = $self->split_list( $opt->{oslvm} ) if defined( $opt->{oslvm} );
	$args{images}  = $self->split_list( $opt->{image} ) if defined( $opt->{image} );
	if ( defined( $opt->{host} ) ) {
		if ( $opt->{host} ) {
			$args{host} = JSON::true();
		} else {
			$args{host} = JSON::false();
		}
	}

	return \%args;
} ## end sub _args

sub action_list {
	my ( $self, $opt ) = @_;

	my $result = $self->call( 'package.list', $self->_args($opt) );
	$self->print_table(
		columns => [
			'full_name', 'oslvm',  'image',   'name', 'version',   'update_version',
			'arch',      'origin', 'manager', 'repo', 'automatic', 'present',
			'last_seen'
		],
		rows => $result->{rows},
	);

	return;
} ## end sub action_list

sub action_summary {
	my ( $self, $opt ) = @_;

	my $result = $self->call( 'package.summary', $self->_args($opt) );
	$self->print_table( columns => [ 'name', 'version', 'instances', 'oslvms' ], rows => $result->{rows} );

	return;
}

sub action_export {
	my ( $self, $opt ) = @_;

	my %extensions = ( cyclonedx => 'cdx.json', spdx => 'spdx.json' );
	my $format     = $opt->{format} // '';
	if ( !defined( $extensions{$format} ) ) {
		die( '--format must be cyclonedx or spdx' . "\n" );
	}
	my $output = $opt->{output};
	if ( $opt->{combined} && defined($output) && -d $output ) {
		die( '--combined writes one file, but "' . $output . '" is a dir' . "\n" );
	}

	my $instances = $self->call( 'package.export', $self->instance_filter($opt) )->{instances};
	if ( !defined( $instances->[0] ) ) {
		die( 'no matching instances with packages' . "\n" );
	}

	require Monitoring::Sneck::DangerNoodle::SBOM;
	my $build = Monitoring::Sneck::DangerNoodle::SBOM->can($format);
	if ( $opt->{combined} ) {
		$self->_write_sbom( $build->( $instances, combined => 1 ), $output );
		return;
	}
	if ( defined($output) && -d $output ) {
		foreach my $instance ( @{$instances} ) {
			$self->_write_sbom( $build->( [$instance] ),
				$output . '/' . $instance->{full_name} . '.' . $extensions{$format} );
		}
		return;
	}
	if ( scalar( @{$instances} ) > 1 ) {
		die(
				  scalar( @{$instances} )
				. ' instances matched, give -o a dir for one file each, or --combined for one document'
				. "\n" );
	}
	$self->_write_sbom( $build->($instances), $output );

	return;
} ## end sub action_export

# _write_sbom
#
# Writes a SBOM document as JSON.
#
# Args...
#   - document :: Hash ref from cyclonedx or spdx in
#     Monitoring::Sneck::DangerNoodle::SBOM.
#   - path :: File to write to, or undef for standard output.
#
# Returns nothing. Dies if the file can not be written.
#
# Example...
#   $self->_write_sbom( $document, 'www:web:web-01.cdx.json' );
sub _write_sbom {
	my ( $self, $document, $path ) = @_;

	my $json = JSON->new->utf8->canonical->pretty->encode($document);
	if ( !defined($path) ) {
		binmode( STDOUT, ':raw' );
		print $json;
		return;
	}
	if ( !write_file( $path, { binmode => ':raw', atomic => 1, err_mode => 'quiet' }, $json ) ) {
		die( 'failed to write "' . $path . '": ' . $OS_ERROR . "\n" );
	}

	return;
} ## end sub _write_sbom

1;
