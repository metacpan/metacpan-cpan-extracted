package Monitoring::Sneck::DangerNoodle::Waivers;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use JSON;
use Monitoring::Sneck::DangerNoodle::Target
	qw(compile_patterns patterns_match instance_matches pattern_errors scope_errors compile_vars);

=head1 NAME

Monitoring::Sneck::DangerNoodle::Waivers - central compliance waivers

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Waivers;

    my $waivers = Monitoring::Sneck::DangerNoodle::Waivers->new(
        schema => $schema,
        jobs   => $jobs,
    );

    my $values = $waivers->clean_values(
        {
            description => 'legacy boxes, ticket 1234',
            controls    => ['CIS-2.2.18'],
            groups      => ['legacy'],
            until       => '2026-12-31 23:59:59',
        }
    );
    my $row = $waivers->save( $values, undef, 'nss:jdoe' );

=head1 DESCRIPTION

A central waiver waives compliance checks across many instances without
editing each one's sneck config. It matches on what is checked and where.

- checks :: Patterns for the compliance check name.

- controls :: Patterns for the control.

- framework :: If set, only checks with this framework match.

- slugs, groups, instances :: Patterns for the instances it applies to,
the same as job targets. Empty ones match everything.

- os, os_releases, kernels :: Patterns for the OS, OS release, and
kernel of the instances it applies to, from their inventory, the same
as the job targets C<os_targets>, C<os_release_targets>, and
C<kernel_targets>. An instance without an inventory never matches these.

- vars :: CMDB var names to patterns, as C<var_targets> on jobs. Every
name given must match.

- ticket_id :: An optional ticket reference, kept for the record.

At least one of C<checks> or C<controls> is required. If both are
given, both must match. Patterns are whole names, globs, or regexes, as
described in L<Monitoring::Sneck::DangerNoodle::Target>.

Every waiver needs a description saying why and a C<until> time, after
which it no longer applies. Like sneck's own waivers, it only applies to
checks that are warning, critical, or unknown. Errored is never waived,
as that means the check itself is broken. A check waived by its sneck
config stays waived by that.

When more than one waiver matches, the oldest wins.

=head1 METHODS

=head2 new

- schema :: A connected L<Monitoring::Sneck::DangerNoodle::Schema>.

- jobs :: A L<Monitoring::Sneck::DangerNoodle::Jobs> object, for the
instance list.

=cut

our @PATTERN_FIELDS = ( qw(checks controls), @Monitoring::Sneck::DangerNoodle::Target::SCOPE_FIELDS );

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

Validates the args for creating or editing a waiver and returns a hash
ref of column values. Dies listing every problem.

The first arg is a hash ref of C<description>, C<ticket_id>, C<checks>,
C<controls>, C<framework>, C<slugs>, C<groups>, C<instances>, C<os>,
C<os_releases>, C<kernels>, C<vars>, and C<until>. C<vars> is a hash of
CMDB var names to patterns, as for C<var_targets> on jobs. C<until> is
anything PostgreSQL takes as a timestamptz, which must be in the
future. A bare date, such as C<2026-12-31>, means through the end of
that day, local time, the same as C<waived_until> in sneck.

The second arg is the existing row when editing, in which case keys not
given keep their current value.

    my $values = $waivers->clean_values( { until => '2027-03-31' }, $row );

=cut

sub clean_values {
	my ( $self, $args, $row ) = @_;

	if ( ref($args) ne 'HASH' ) {
		die('args must be a hash');
	}

	my %values;
	foreach my $field (@PATTERN_FIELDS) {
		$values{$field} = [];
	}
	$values{vars} = {};
	if ( defined($row) ) {
		%values = $row->get_columns;
		foreach my $column (qw(id created_by ctime mtime)) {
			delete( $values{$column} );
		}
		$values{vars} = $row->vars;
	}
	foreach my $key ( 'description', 'ticket_id', 'framework', 'until', @PATTERN_FIELDS, 'vars' ) {
		$values{$key} = $args->{$key} if exists( $args->{$key} );
	}

	my @errors;
	if ( !defined( $values{description} ) || ref( $values{description} ) || $values{description} !~ /\S/ ) {
		push( @errors, '"description" is required, saying why it is waived' );
	}
	foreach my $string (qw(ticket_id framework)) {
		if ( defined( $values{$string} ) && ( ref( $values{$string} ) || $values{$string} eq '' ) ) {
			push( @errors, '"' . $string . '" must be a non-empty string' );
		}
	}

	push( @errors, pattern_errors( \%values, [ 'checks', 'controls' ] ), scope_errors( \%values ) );
	if ( !defined( $values{checks}[0] ) && !defined( $values{controls}[0] ) ) {
		push( @errors, 'at least one check or control pattern is required' );
	}

	push( @errors, until_errors( $self->{schema}, \%values ) );

	if ( defined( $errors[0] ) ) {
		die( join( "\n", @errors ) );
	}

	return \%values;
} ## end sub clean_values

=head2 matched_instances

Returns an array ref of the instances a waiver's scope matches, its
slug, group, instance, OS, OS release, and kernel patterns plus
C<vars>, as from L<Monitoring::Sneck::DangerNoodle::Jobs/instances>.
Takes a hash ref from L</clean_values> or a row.

    my $matched = $waivers->matched_instances($row);

=cut

sub matched_instances {
	my ( $self, $values ) = @_;

	my $compiled = compile_scope($values);

	return [ grep { instance_matches( $compiled, $_ ) } @{ $self->{jobs}->instances } ];
}

=head2 save

Creates or updates a waiver. Takes the values from L</clean_values>,
the row to update or undef to create one, and who is doing it, for the
history. Returns the row, reloaded.

    my $row = $waivers->save( $values, undef, 'nss:jdoe' );

=cut

sub save {
	my ( $self, $values, $row, $who ) = @_;

	return $self->{schema}->save_row( 'ComplianceWaiver', $values, $row, $who );
}

=head2 remove

Deletes a waiver. Takes the row and who is doing it, for the history.
Returns nothing.

    $waivers->remove( $row, 'nss:jdoe' );

=cut

sub remove {
	my ( $self, $row, $who ) = @_;

	$self->{schema}->remove_row( $row, $who );

	return;
}

=head2 active

Returns an array ref of the waivers that have not expired, oldest first,
compiled for L</match>. Each is a hash ref with C<id> and C<framework>,
plus the compiled patterns under their field names and C<vars>.
Waivers with a broken pattern are left out, so they never waive
anything.

    my $active = $waivers->active;

=cut

sub active {
	my ($self) = @_;

	my @active;
	my $waiver_rows = $self->{schema}->resultset('ComplianceWaiver')
		->search( { until => { '>' => \'now()' } }, { order_by => 'id' } );
	while ( my $row = $waiver_rows->next ) {
		my %waiver   = ( id => $row->id, framework => $row->framework );
		my $compiled = eval {
			foreach my $key (@PATTERN_FIELDS) {
				$waiver{$key} = compile_patterns( $row->get_column($key),
					$Monitoring::Sneck::DangerNoodle::Target::TEXT_FIELDS{$key} );
			}
			$waiver{vars} = compile_vars( $row->vars );
			1;
		};
		# A broken pattern should not waive anything.
		push( @active, \%waiver ) if $compiled;
	} ## end while ( my $row = $waiver_rows->next )

	return \@active;
} ## end sub active

=head1 FUNCTIONS

=head2 match

Returns the ID of the first waiver from L</active> that matches a
compliance result, or undef if none do. Does not look at the state of
the result.

- active :: Array ref from L</active>.

- instance :: The instance, as a hash ref from
L<Monitoring::Sneck::DangerNoodle::Jobs/instances>.

- result :: Hash ref with C<name>, and optionally C<control> and
C<framework>.

    my $waiver_id = match( $active, $instance, { name => 'telnet_off', control => 'CIS-2.2.18' } );

=cut

sub match {
	my ( $active, $instance, $result ) = @_;

	foreach my $waiver ( @{$active} ) {
		if ( defined( $waiver->{framework} ) ) {
			my $result_framework = $result->{framework} // '';
			next if $result_framework ne $waiver->{framework};
		}
		if ( defined( $waiver->{checks} ) ) {
			next if !patterns_match( $waiver->{checks}, $result->{name} );
		}
		if ( defined( $waiver->{controls} ) ) {
			next if !defined( $result->{control} );
			next if !patterns_match( $waiver->{controls}, $result->{control} );
		}
		next if !instance_matches( $waiver, $instance );
		return $waiver->{id};
	} ## end foreach my $waiver ( @{$active} )

	return undef;
} ## end sub match

=head2 until_errors

Checks C<until> in a hash ref of values is a valid time in the future,
using the database to parse it. A bare date, such as C<2026-12-31>, is
changed in place to the end of that day. Returns a list of errors, empty
if all is well.

    my @errors = until_errors( $schema, \%values );

=cut

sub until_errors {
	my ( $schema, $values ) = @_;

	my $until         = $values->{until};
	my $until_missing = 0;
	if ( !defined($until) ) {
		$until_missing = 1;
	} elsif ( ref($until) ) {
		$until_missing = 1;
	} elsif ( $until eq '' ) {
		$until_missing = 1;
	}
	if ($until_missing) {
		return ('"until" is required');
	}

	# A bare date means through the end of that day, same as sneck.
	$values->{until} .= ' 23:59:59' if $values->{until} =~ /\A[0-9]{4}-[0-9]{2}-[0-9]{2}\z/;
	my $future = $schema->in_future( $values->{until} );
	return ('"until" is not a valid time')   if !defined($future);
	return ('"until" must be in the future') if !$future;

	return ();
} ## end sub until_errors

=head2 compile_scope

Compiles the instance scope of a waiver or vulnerability exception for
L<Monitoring::Sneck::DangerNoodle::Target/instance_matches>. Takes a
hash ref of values or a row. Dies if a pattern is bad.

    my $compiled = compile_scope($row);

=cut

sub compile_scope {
	my ($values) = @_;

	if ( ref($values) ne 'HASH' ) {
		$values = { $values->get_columns };
	}
	my %compiled;
	foreach my $key (@Monitoring::Sneck::DangerNoodle::Target::SCOPE_FIELDS) {
		$compiled{$key}
			= compile_patterns( $values->{$key}, $Monitoring::Sneck::DangerNoodle::Target::TEXT_FIELDS{$key} );
	}
	my $vars = $values->{vars};
	if ( ref($vars) ne 'HASH' ) {
		$vars = JSON->new->decode( $values->{vars} // '{}' );
	}
	$compiled{vars} = compile_vars($vars);

	return \%compiled;
} ## end sub compile_scope

1;
