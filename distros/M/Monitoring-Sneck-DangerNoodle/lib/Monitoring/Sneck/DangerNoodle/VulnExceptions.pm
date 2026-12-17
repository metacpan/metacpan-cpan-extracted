package Monitoring::Sneck::DangerNoodle::VulnExceptions;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use List::Util                               qw(any);
use Monitoring::Sneck::DangerNoodle::Target
	qw(compile_patterns patterns_match instance_matches pattern_errors scope_errors);
use Monitoring::Sneck::DangerNoodle::Waivers ();
use Monitoring::Sneck::DangerNoodle::CMDB    ();

=head1 NAME

Monitoring::Sneck::DangerNoodle::VulnExceptions - accepted and not affected vulnerability findings

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::VulnExceptions;

    my $exceptions = Monitoring::Sneck::DangerNoodle::VulnExceptions->new(
        schema => $schema,
        jobs   => $jobs,
    );

    my $values = $exceptions->clean_values(
        {
            description => 'no network listener on these, ticket 1234',
            cves        => ['CVE-2024-6387'],
            groups      => ['batch'],
            until       => '2026-12-31',
        }
    );
    my $row = $exceptions->save( $values, undef, 'nss:jdoe' );

    my $active = $exceptions->active;
    my $exception = Monitoring::Sneck::DangerNoodle::VulnExceptions::match( $active, $instance, $vuln_row );

=head1 DESCRIPTION

A vulnerability exception marks known vulnerabilities found on a set of
instances as dealt with, so they drop out of summaries and the extend
counts while still being listed. They are matched when vulnerabilities
are read, so changes and expiry take effect at once.

It matches on what was found and where.

- vuln_ids :: Patterns for the vulnerability ID, such as a CVE, VuXML
ID, or advisory ID.

- cves :: Patterns for the CVEs, matched against each CVE of the
finding and its ID.

- packages :: Patterns for the package. A perl, python, or php module
named as in a C<packages> var, such as C<perl:JSON::XS> or
C<python:requests@3.12>, matches the package of it on every OS, such as
C<p5-JSON-XS> and C<libjson-xs-perl>, by what the agent says the package
is, see L<Monitoring::Sneck::DangerNoodle::CMDB/LANGUAGE MODULES>.

- targets :: Patterns for the file a language package was found in.
Findings without one never match these.

- slugs, groups, instances, os, os_releases, kernels, vars :: The
instances it applies to, the same as for central compliance waivers.
See L<Monitoring::Sneck::DangerNoodle::Waivers>. Empty ones match
everything.

- oslvms :: Patterns for the OSLVM a finding is in, its C<kind/name>,
such as C<jail/www>. With them, only findings inside matching OSLVMs are
covered, never the host's own. Without them, findings on the host and
in its OSLVMs alike are covered.

- images :: Patterns for the image a Docker or Podman container's
finding came from, such as C<redis:7>, matched as text, so a finding
can be accepted in an image wherever it runs. Findings not from an image
never match these.

At least one of C<vuln_ids>, C<cves>, C<packages>, or C<targets> is
required, and every one given must match. Patterns are literal text,
globs, or regexes, matched as text, see
L<Monitoring::Sneck::DangerNoodle::Target>.

C<state> is C<accepted>, the default, for a risk that is known and
accepted, or C<not_affected>, for a finding that does not apply, such as
the vulnerable code not being used. A not affected exception may give a
C<justification>, one of L</JUSTIFICATIONS>, the same as CycloneDX's.

Every exception needs a description saying why and a C<until> time,
after which it no longer applies. When more than one matches, the oldest
wins.

=head1 VARIABLES

=head2 MATCH_FIELDS

The finding pattern columns, C<vuln_ids>, C<cves>, C<packages>, and
C<targets>.

=head2 STATES

C<accepted> and C<not_affected>.

=head2 FIELDS

The columns L</clean_values> takes, C<description>, C<ticket_id>,
C<state>, C<justification>, C<until>, the L</MATCH_FIELDS>, C<oslvms>,
C<images>, the instance patterns, and C<vars>.

=head2 JUSTIFICATIONS

C<code_not_present>, C<code_not_reachable>, C<requires_configuration>,
C<requires_dependency>, C<requires_environment>,
C<protected_by_compiler>, C<protected_at_runtime>,
C<protected_at_perimeter>, and C<protected_by_mitigating_control>.

=cut

our @MATCH_FIELDS = qw(vuln_ids cves packages targets);

our @STATES = qw(accepted not_affected);

our @JUSTIFICATIONS = qw(
	code_not_present code_not_reachable requires_configuration requires_dependency
	requires_environment protected_by_compiler protected_at_runtime protected_at_perimeter
	protected_by_mitigating_control
);

# The columns taken by clean_values.
our @FIELDS = (
	qw(description ticket_id state justification until),
	@MATCH_FIELDS, 'oslvms', 'images', @Monitoring::Sneck::DangerNoodle::Target::SCOPE_FIELDS, 'vars'
);

=head1 METHODS

=head2 new

- schema :: A connected L<Monitoring::Sneck::DangerNoodle::Schema>.

- jobs :: A L<Monitoring::Sneck::DangerNoodle::Jobs> object, for the
instance list.

=cut

sub new {
	my ( $blank, %opts ) = @_;

	foreach my $required (qw(schema jobs)) {
		if ( !defined( $opts{$required} ) ) {
			die( '"' . $required . '" not specified' );
		}
	}

	my $self = {
		schema => $opts{schema},
		jobs   => $opts{jobs},
	};
	bless $self;

	return $self;
} ## end sub new

=head2 clean_values

Validates the args for creating or editing an exception and returns a
hash ref of column values. Dies listing every problem.

The first arg is a hash ref of any of L</FIELDS>, C<until> being
anything PostgreSQL takes as a timestamptz, which must be in the future,
a bare date meaning through the end of that day. The second is the
existing row when editing, in which case keys not given keep their
current value. A justification is only allowed when not affected, and
is cleared when the state changes to accepted.

    my $values = $exceptions->clean_values( { until => '2027-03-31' }, $row );

=cut

sub clean_values {
	my ( $self, $args, $row ) = @_;

	if ( ref($args) ne 'HASH' ) {
		die('args must be a hash');
	}

	my %values = ( state => 'accepted', vars => {} );
	if ( defined($row) ) {
		%values = $row->get_columns;
		foreach my $column (qw(id created_by ctime mtime)) {
			delete( $values{$column} );
		}
		$values{vars} = $row->vars;
	}
	foreach my $key (@FIELDS) {
		$values{$key} = $args->{$key} if exists( $args->{$key} );
	}

	my @errors;
	if ( !defined( $values{description} ) || ref( $values{description} ) || $values{description} !~ /\S/ ) {
		push( @errors, '"description" is required, saying why' );
	}
	if ( defined( $values{ticket_id} ) && ( ref( $values{ticket_id} ) || $values{ticket_id} eq '' ) ) {
		push( @errors, '"ticket_id" must be a non-empty string' );
	}

	$values{state} //= 'accepted';
	my $state_known = 0;
	if ( !ref( $values{state} ) ) {
		$state_known = any { $_ eq $values{state} } @STATES;
	}
	if ( !$state_known ) {
		push( @errors, '"state" must be one of: ' . join( ', ', @STATES ) );
	}
	# Changing to accepted drops a justification left from not affected.
	my $state_given         = exists( $args->{state} );
	my $justification_given = exists( $args->{justification} );
	my $is_accepted         = $values{state} eq 'accepted';
	if ( $state_given && !$justification_given && $is_accepted ) {
		$values{justification} = undef;
	}
	if ( defined( $values{justification} ) ) {
		my $justification_known = 0;
		if ( !ref( $values{justification} ) ) {
			$justification_known = any { $_ eq $values{justification} } @JUSTIFICATIONS;
		}
		if ( !$justification_known ) {
			push( @errors, '"justification" must be one of: ' . join( ', ', @JUSTIFICATIONS ) );
		} elsif ( $values{state} ne 'not_affected' ) {
			push( @errors, '"justification" is only for not_affected' );
		}
	} ## end if ( defined( $values{justification} ) )

	push(
		@errors,
		pattern_errors( \%values, [ @MATCH_FIELDS, 'oslvms', 'images' ], 1 ),
		scope_errors( \%values )
	);
	my $has_match_pattern = any { defined( $values{$_}[0] ) } @MATCH_FIELDS;
	if ( !$has_match_pattern ) {
		push( @errors, 'at least one vulnerability ID, CVE, package, or target pattern is required' );
	}

	push( @errors, Monitoring::Sneck::DangerNoodle::Waivers::until_errors( $self->{schema}, \%values ) );

	if ( defined( $errors[0] ) ) {
		die( join( "\n", @errors ) );
	}

	return \%values;
} ## end sub clean_values

=head2 matched_instances

Returns an array ref of the instances an exception's scope matches, as
from L<Monitoring::Sneck::DangerNoodle::Jobs/instances>. Takes a hash
ref from L</clean_values> or a row.

    my $matched = $exceptions->matched_instances($row);

=cut

sub matched_instances {
	my ( $self, $values ) = @_;

	my $compiled = Monitoring::Sneck::DangerNoodle::Waivers::compile_scope($values);

	return [ grep { instance_matches( $compiled, $_ ) } @{ $self->{jobs}->instances } ];
}

=head2 save

Creates or updates an exception. Takes the values from
L</clean_values>, the row to update or undef to create one, and who is
doing it, for the history. Returns the row, reloaded.

    my $row = $exceptions->save( $values, undef, 'nss:jdoe' );

=cut

sub save {
	my ( $self, $values, $row, $who ) = @_;

	return $self->{schema}->save_row( 'VulnException', $values, $row, $who );
}

=head2 remove

Deletes an exception. Takes the row and who is doing it, for the
history. Returns nothing.

    $exceptions->remove( $row, 'nss:jdoe' );

=cut

sub remove {
	my ( $self, $row, $who ) = @_;

	$self->{schema}->remove_row( $row, $who );

	return;
}

=head2 active

Returns an array ref of the exceptions that have not expired, oldest
first, compiled for L</match>. Each is a hash ref with C<id>, C<state>,
C<justification>, C<description>, C<ticket_id>, and C<until>, plus the
compiled patterns. Exceptions with a broken pattern are left out, so
they never hide anything.

    my $active = $exceptions->active;

=cut

sub active {
	my ($self) = @_;

	my @active;
	my $exception_rows
		= $self->{schema}->resultset('VulnException')->search( { until => { '>' => \'now()' } }, { order_by => 'id' } );
	while ( my $row = $exception_rows->next ) {
		my %exception;
		foreach my $column (qw(id state justification description ticket_id until)) {
			$exception{$column} = $row->get_column($column);
		}
		my $compiled = eval {
			$exception{package_modules} = package_modules( $row->get_column('packages') );
			$exception{scope}           = Monitoring::Sneck::DangerNoodle::Waivers::compile_scope($row);
			foreach my $field ( @MATCH_FIELDS, 'oslvms', 'images' ) {
				$exception{$field} = compile_patterns( $row->get_column($field), 1 );
			}
			1;
		};
		push( @active, \%exception ) if $compiled;
	} ## end while ( my $row = $exception_rows->next )

	return \@active;
} ## end sub active

=head1 FUNCTIONS

=head2 match

Returns the first exception from L</active> that matches a finding, or
undef if none do.

- active :: Array ref from L</active>.

- instance :: The instance, as a hash ref from
L<Monitoring::Sneck::DangerNoodle::Jobs/instances>.

- vuln :: The finding, a hash ref with C<vuln_id>, and optionally
C<cves>, comma separated, C<package>, C<target>, C<oslvm>, the OSLVM
it is in, undef for the host's own, C<image>, the image of the
container it is in, if any, and C<module>, a array ref of what language
module its package is, as from L</module_names>, if it is one.

    my $exception = match( $active, $instance, { vuln_id => 'CVE-2024-6387', package => 'openssh-server' } );

=cut

sub match {
	my ( $active, $instance, $vuln ) = @_;

	my @cve_candidates;
	if ( defined( $vuln->{vuln_id} ) ) {
		push( @cve_candidates, $vuln->{vuln_id} );
	}
	my $cves_text = $vuln->{cves} // '';
	push( @cve_candidates, split( /\s*,\s*/, $cves_text ) );
	my @cves = grep { $_ ne '' } @cve_candidates;
	foreach my $exception ( @{$active} ) {
		next if !patterns_match( $exception->{vuln_ids}, $vuln->{vuln_id} );
		if ( defined( $exception->{cves} ) ) {
			next if !patterns_match( $exception->{cves}, \@cves );
		}
		if ( !patterns_match( $exception->{packages}, $vuln->{package} ) ) {
			next if !grep { $exception->{package_modules}{$_} } @{ $vuln->{module} // [] };
		}
		next if !patterns_match( $exception->{targets}, $vuln->{target} );
		next if !patterns_match( $exception->{oslvms},  $vuln->{oslvm}, 1 );
		next if !patterns_match( $exception->{images},  $vuln->{image}, 1 );
		next if !instance_matches( $exception->{scope}, $instance );
		return $exception;
	} ## end foreach my $exception ( @{$active} )

	return undef;
} ## end sub match

=head2 package_modules

Picks the language module names, such as C<perl:JSON::XS>, out of the
package patterns of an exception, normalized, as L</module_names> gives
them. Returns a hash ref of them, empty if there are none.

    package_modules( [ 'perl:JSON::XS', 'openssl*' ] );    # { 'perl:json::xs' => 1 }

=cut

sub package_modules {
	my ($patterns) = @_;

	my %modules;
	foreach my $pattern ( ref($patterns) eq 'ARRAY' ? @{$patterns} : () ) {
		my $split = Monitoring::Sneck::DangerNoodle::CMDB::split_module_name($pattern);
		next if !defined($split) || defined( $split->{error} );
		my $name = $split->{language} . ':'
			. Monitoring::Sneck::DangerNoodle::CMDB::module_key( $split->{language}, $split->{module} );
		$name .= '@' . $split->{version} if defined( $split->{version} );
		$modules{$name} = 1;
	}

	return \%modules;
} ## end sub package_modules

=head2 module_names

Gives the names a package of a language module matches as, from its
inventory row's C<language>, C<language_version>, and C<module>, the
module and, with a version, the module at it. Returns a array ref, empty
if it is not a module.

    module_names( 'python', '3.11', 'requests' );    # [ 'python:requests', 'python:requests@3.11' ]

=cut

sub module_names {
	my ( $language, $language_version, $module ) = @_;

	return [] if !defined($language) || !defined($module);
	my $name  = $language . ':' . Monitoring::Sneck::DangerNoodle::CMDB::module_key( $language, $module );
	my @names = ($name);
	push( @names, $name . '@' . $language_version ) if defined($language_version);

	return \@names;
} ## end sub module_names

1;
