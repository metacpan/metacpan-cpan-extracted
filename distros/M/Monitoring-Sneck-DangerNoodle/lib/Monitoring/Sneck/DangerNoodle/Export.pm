package Monitoring::Sneck::DangerNoodle::Export;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use JSON;
use Monitoring::Sneck::DangerNoodle::ACL;
use Monitoring::Sneck::DangerNoodle::Cron;
use List::Util                              qw(first);
use Monitoring::Sneck::DangerNoodle::Names  qw(valid_name strip_error);
use Monitoring::Sneck::DangerNoodle::Target qw(validate_patterns);
use Monitoring::Sneck::DangerNoodle::Templates;
use Monitoring::Sneck::DangerNoodle::Waivers;
use Monitoring::Sneck::DangerNoodle::VulnExceptions;

=head1 NAME

Monitoring::Sneck::DangerNoodle::Export - export and import the DangerNoodle setup as JSON

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Export;

    my $export = Monitoring::Sneck::DangerNoodle::Export->new(
        schema          => $schema,
        templates       => $templates,
        cron            => $cron,
        waivers         => $waivers,
        vuln_exceptions => $vuln_exceptions,
        secrets         => $secrets,
    );

    my $data = $export->export_config;
    my $plan = $export->import_config( $data, dry_run => 1, who => 'nss:jdoe' );

=head1 DESCRIPTION

Exports the setup, as opposed to what agents report or jobs did, so it
can be kept in git or brought back after losing the database. Instances
and their API keys are not part of it, as agents register themselves.

- slugs, groups :: By name, with descriptions.

- templates :: By name, with their job values, min_interval, and
sign_until.

- crons :: By name, with the template they use by name, if any, and only
the values they override when they use one.

- acl :: Every ACL entry. Entries have no names, so one counts as the
same if every field matches.

- waivers :: Central waivers that have not expired. One counts as the
same if its checks, controls, framework, and instance patterns match,
and then its description, ticket, and expiry are updated.

- vuln_exceptions :: Vulnerability exceptions that have not expired. One
counts as the same if its vulnerability ID, CVE, package, target, and
instance patterns match, and then its state, justification, description,
ticket, and expiry are updated.

- secrets :: Names, descriptions, and where they may be used. Values
are never exported, so secrets missing on import are skipped, to be
created with C<dangernoodle secret create>.

=head1 IMPORTING

Everything in the file is created or updated. With C<replace>, what is
not in the file is deleted too, for the types in it. It all happens in
one transaction, so a problem with any of it changes nothing. A dry run
makes the changes and rolls them back, so it catches the same problems.

Links only name templates, so once everything is in, every chain link
of a template or cron must name a template that exists. An import that
leaves a link pointing at a template C<replace> deleted, or that was
never there, fails.

=head1 METHODS

=head2 new

Takes C<schema>, and the C<templates>, C<cron>, C<waivers>,
C<vuln_exceptions>, and C<secrets> objects whose checks importing goes
through.

=cut

# The types, in the order they are imported in.
our @TYPES = qw(slugs groups templates crons acl waivers vuln_exceptions secrets);

# ACL, waiver, and exception fields.
my @ACL_FIELDS       = qw(permission description nss_users nss_groups slugs groups instances);
my @WAIVER_LOOKUP    = ( 'framework',   @Monitoring::Sneck::DangerNoodle::Waivers::PATTERN_FIELDS, 'vars' );
my @WAIVER_FIELDS    = ( 'description', 'ticket_id', 'until', @WAIVER_LOOKUP );
my @EXCEPTION_LOOKUP = (
	@Monitoring::Sneck::DangerNoodle::VulnExceptions::MATCH_FIELDS,
	@Monitoring::Sneck::DangerNoodle::Target::SCOPE_FIELDS, 'vars'
);
my @EXCEPTION_FIELDS = ( qw(description ticket_id state justification until), @EXCEPTION_LOOKUP );

sub new {
	my ( $blank, %opts ) = @_;

	foreach my $required (qw(schema templates cron waivers vuln_exceptions secrets)) {
		if ( !defined( $opts{$required} ) ) {
			die( '"' . $required . '" not specified' );
		}
	}

	my $self = {
		schema          => $opts{schema},
		templates       => $opts{templates},
		cron            => $opts{cron},
		waivers         => $opts{waivers},
		vuln_exceptions => $opts{vuln_exceptions},
		secrets         => $opts{secrets},
	};
	bless $self;

	return $self;
} ## end sub new

=head2 export_config

Returns a hash ref of the setup, with C<version>, 1, and an array ref per
type, as described above. Takes an optional array ref of types to limit
it to.

    my $data = $export->export_config( [ 'templates', 'crons' ] );

=cut

sub export_config {
	my ( $self, $types ) = @_;

	my $checked_types = _check_types($types);
	my %wanted;
	foreach my $type ( @{$checked_types} ) {
		$wanted{$type} = 1;
	}
	my %data = ( version => 1 );
	foreach my $type (@TYPES) {
		next if !$wanted{$type};
		$data{$type} = [ map { $self->_entry( $type, $_ ) } $self->_rows($type) ];
	}

	return \%data;
} ## end sub export_config

=head2 import_config

Imports a hash ref from L</export_config>. Returns a hash ref with a key
per type imported, each a hash ref of C<create>, C<update>, C<delete>,
and C<skip>, array refs of the entries each applied to, and
C<unchanged>, a count. It also has C<waivers_changed>, true if any
waivers changed, as results then need their waivers worked out again.
Dies listing the problem if any of it fails, changing nothing.

- dry_run :: If true, nothing is kept.

- replace :: If true, what is not in the file is deleted, for the types
in it.

- who :: Who is doing it, for history.

- types :: Optional array ref of types to limit it to.

    my $plan = $export->import_config( $data, replace => 1, who => 'nss:jdoe' );

=cut

sub import_config {
	my ( $self, $data, %opts ) = @_;

	if ( ref($data) ne 'HASH' ) {
		die('the import must be a JSON object');
	}
	if ( ( $data->{version} // '' ) ne '1' ) {
		die( 'unsupported export version "' . ( $data->{version} // 'undef' ) . '"' );
	}
	my $checked_types = _check_types( $opts{types} );
	my %wanted;
	foreach my $type ( @{$checked_types} ) {
		$wanted{$type} = 1;
	}
	my @types;
	foreach my $type (@TYPES) {
		next if !$wanted{$type};
		next if !defined( $data->{$type} );
		push( @types, $type );
	}
	foreach my $type (@types) {
		if ( ref( $data->{$type} ) ne 'ARRAY' ) {
			die( '"' . $type . '" must be a array' );
		}
		foreach my $entry ( @{ $data->{$type} } ) {
			if ( ref($entry) ne 'HASH' ) {
				die( 'every entry of "' . $type . '" must be a object' );
			}
		}
	} ## end foreach my $type (@types)

	my %plan;
	foreach my $type (@types) {
		$plan{$type} = {
			create    => [],
			update    => [],
			delete    => [],
			skip      => [],
			unchanged => 0,
		};
	}
	$self->{schema}->txn_dry_run(
		$opts{who},
		$opts{dry_run},
		sub {
			# Deleting goes the other way, so crons go before the templates
			# they use and anything using a slug or group goes first.
			if ( $opts{replace} ) {
				foreach my $type ( reverse(@types) ) {
					$self->_delete_missing( $type, $data->{$type}, $plan{$type} );
				}
			}
			foreach my $type (@types) {
				foreach my $entry ( @{ $data->{$type} } ) {
					$self->_import_entry( $type, $entry, $plan{$type}, $opts{who} );
				}
			}
			# Links name templates only by name, so are checked once all is in.
			$self->_check_links;
		}
	);

	my $waivers = $plan{waivers} // {};
	$plan{waivers_changed} = 0;
	foreach my $action (qw(create update delete)) {
		my $waiver_labels = $waivers->{$action} // [];
		if ( @{$waiver_labels} ) {
			$plan{waivers_changed} = 1;
		}
	}

	return \%plan;
} ## end sub import_config

# _check_types
#
# Checks a list of types.
#
# Args...
#   - types :: Optional array ref of type names.
#
# Returns a array ref of the types, or all of @TYPES if none were given.
# Dies if one is unknown.
#
# Example...
#   _check_types( ['crons'] );    # ['crons']
sub _check_types {
	my ($types) = @_;

	if ( !defined($types) ) {
		return [@TYPES];
	}
	if ( ref($types) eq 'ARRAY' && !defined( $types->[0] ) ) {
		return [@TYPES];
	}
	if ( ref($types) ne 'ARRAY' ) {
		die('"types" must be a array');
	}
	my %known;
	foreach my $type (@TYPES) {
		$known{$type} = 1;
	}
	foreach my $type ( @{$types} ) {
		if ( !defined($type) || !$known{$type} ) {
			die( 'unknown type "' . ( $type // '' ) . '", must be one of: ' . join( ', ', @TYPES ) );
		}
	}

	return $types;
} ## end sub _check_types

# _rows
#
# Fetches the existing rows of a type, as exported.
#
# Args...
#   - type :: One of @TYPES.
#
# Returns a list of rows. Waivers and vulnerability exceptions that have expired are
# left out.
#
# Example...
#   my @rows = $self->_rows('templates');
sub _rows {
	my ( $self, $type ) = @_;

	my %source = (
		slugs           => [ 'Slug',             { order_by => 'name' } ],
		groups          => [ 'Group',            { order_by => 'name' } ],
		templates       => [ 'Template',         { order_by => 'name' } ],
		crons           => [ 'Cron',             { order_by => 'name' } ],
		acl             => [ 'ACL',              { order_by => [ 'permission', 'id' ] } ],
		waivers         => [ 'ComplianceWaiver', { order_by => 'id' } ],
		vuln_exceptions => [ 'VulnException',    { order_by => 'id' } ],
		secrets         => [ 'Secret',           { order_by => 'name' } ],
	);
	my ( $class, $attrs ) = @{ $source{$type} };
	my %search;
	if ( $type eq 'waivers' || $type eq 'vuln_exceptions' ) {
		$search{until} = { '>' => \'now()' };
	}

	return $self->{schema}->resultset($class)->search( \%search, $attrs )->all;
} ## end sub _rows

# _entry
#
# Turns a row into the hash ref exported for it.
#
# Args...
#   - type :: One of @TYPES.
#   - row :: A row of that type.
#
# Returns a hash ref of the fields exported, as described in the POD.
#
# Example...
#   $self->_entry( 'slugs', $row );    # { name => 'www', description => 'web sites' }
sub _entry {
	my ( $self, $type, $row ) = @_;

	my %columns = $row->get_inflated_columns;
	if ( $type eq 'slugs' || $type eq 'groups' ) {
		return { name => $columns{name}, description => $columns{description} };
	}
	if ( $type eq 'templates' ) {
		return { name => $columns{name}, %{ Monitoring::Sneck::DangerNoodle::Templates::stored_values($row) } };
	}
	if ( $type eq 'crons' ) {
		my $entry = _pick_fields(
			\%columns, 'name',
			@Monitoring::Sneck::DangerNoodle::Cron::CRON_FIELDS,
			@Monitoring::Sneck::DangerNoodle::Templates::JOB_FIELDS
		);
		$entry->{template} = undef;
		if ( defined( $columns{template_id} ) ) {
			$entry->{template} = $row->template->name;
		}
		return $entry;
	} ## end if ( $type eq 'crons' )
	if ( $type eq 'acl' ) {
		return _pick_fields( \%columns, @ACL_FIELDS );
	}
	if ( $type eq 'waivers' ) {
		return _pick_fields( \%columns, @WAIVER_FIELDS );
	}
	if ( $type eq 'vuln_exceptions' ) {
		return _pick_fields( \%columns, @EXCEPTION_FIELDS );
	}

	return _pick_fields( \%columns, qw(name description slugs groups instances) );
} ## end sub _entry

# _key
#
# Works out what identifies a entry, to find the existing one it matches.
#
# Args...
#   - type :: One of @TYPES.
#   - entry :: A hash ref as from _entry or a import file.
#
# Returns a string: the name for named types, or canonical JSON of the
# identifying fields for acl, waivers, and vuln_exceptions.
#
# Example...
#   $self->_key( 'acl', { permission => 'job.list', ... } );
sub _key {
	my ( $self, $type, $entry ) = @_;

	if ( $type eq 'acl' ) {
		return _canonical( _pick_fields( $entry, @ACL_FIELDS ) );
	}
	if ( $type eq 'waivers' ) {
		return _canonical( _pick_fields( $entry, @WAIVER_LOOKUP ) );
	}
	if ( $type eq 'vuln_exceptions' ) {
		return _canonical( _pick_fields( $entry, @EXCEPTION_LOOKUP ) );
	}

	return $entry->{name} // '';
} ## end sub _key

# _label
#
# Describes a entry for the plan.
#
# Args...
#   - type :: One of @TYPES.
#   - entry :: A hash ref as from _entry or a import file.
#
# Returns a short string, the name for named types.
#
# Example...
#   $self->_label( 'acl', { permission => 'job.list', nss_groups => ['ops'] } );
#   # 'job.list for groups ops'
sub _label {
	my ( $self, $type, $entry ) = @_;

	if ( $type eq 'acl' ) {
		my @who;
		if ( ref( $entry->{nss_users} ) && @{ $entry->{nss_users} } ) {
			push( @who, 'users ' . join( ',', @{ $entry->{nss_users} } ) );
		}
		if ( ref( $entry->{nss_groups} ) && @{ $entry->{nss_groups} } ) {
			push( @who, 'groups ' . join( ',', @{ $entry->{nss_groups} } ) );
		}
		my $label = $entry->{permission} // '';
		if (@who) {
			$label .= ' for ' . join( ' and ', @who );
		}
		return $label;
	} ## end if ( $type eq 'acl' )
	if ( $type eq 'waivers' || $type eq 'vuln_exceptions' ) {
		return $entry->{description} // '';
	}

	return $entry->{name} // '';
} ## end sub _label

# _check_links
#
# Checks every template's and cron's chain links name a template that
# exists, once an import is done, as links only name them, so one deleted
# by replace or not in the file would otherwise be found missing the
# first time a job is made. See Monitoring::Sneck::DangerNoodle::Templates
# LINKS.
#
# Returns nothing. Dies listing each link naming one that does not exist.
#
# Example...
#   $self->_check_links;
sub _check_links {
	my ($self) = @_;

	my $schema = $self->{schema};
	my %exists;
	foreach my $name ( $schema->resultset('Template')->get_column('name')->all ) {
		$exists{$name} = 1;
	}
	my @errors;
	foreach my $pair ( [ 'Template', 'templates' ], [ 'Cron', 'crons' ] ) {
		my ( $class, $type ) = @{$pair};
		my $rows = $schema->resultset($class)->search( { links => { '!=' => undef } }, { order_by => 'name' } );
		foreach my $row ( $rows->all ) {
			foreach my $link ( @{ $row->links // [] } ) {
				my $linked = $link->{template} // '';
				next if $exists{$linked};
				push( @errors,
					$type . ' "' . $row->name . '": a link names template ' . $linked . ', which does not exist' );
			}
		}
	} ## end foreach my $pair ( [ 'Template', 'templates' ],...)
	die( join( "\n", @errors ) . "\n" ) if defined( $errors[0] );

	return;
} ## end sub _check_links

# _delete_missing
#
# Deletes the existing rows of a type the import does not have, for
# replace.
#
# Args...
#   - type :: One of @TYPES.
#   - entries :: Array ref of the entries being imported.
#   - plan :: The plan hash ref for the type, added to.
#
# Returns nothing. Dies if a row can not be deleted, such as a slug
# instances still use.
#
# Example...
#   $self->_delete_missing( 'crons', $data->{crons}, $plan{crons} );
sub _delete_missing {
	my ( $self, $type, $entries, $plan ) = @_;

	my %keep;
	foreach my $entry ( @{$entries} ) {
		my $key = $self->_key( $type, $entry );
		$keep{$key} = 1;
	}
	foreach my $row ( $self->_rows($type) ) {
		my $entry = $self->_entry( $type, $row );
		next if $keep{ $self->_key( $type, $entry ) };
		my $label = $self->_label( $type, $entry );
		eval { $row->delete; };
		if ($EVAL_ERROR) {
			die( 'failed to delete ' . $type . ' "' . $label . '": ' . strip_error( $EVAL_ERROR, dbic_prefix => 1 ) );
		}
		push( @{ $plan->{delete} }, $label );
	} ## end foreach my $row ( $self->_rows($type) )

	return;
} ## end sub _delete_missing

# _import_entry
#
# Creates or updates one entry, through the same checks as the commands
# that create and edit that type.
#
# Args...
#   - type :: One of @TYPES.
#   - entry :: The hash ref being imported.
#   - plan :: The plan hash ref for the type, added to.
#   - who :: Who is doing it.
#
# Returns nothing. Dies naming the entry if it is not valid.
#
# Example...
#   $self->_import_entry( 'templates', { name => 'uptime', job_type => 'shell', ... }, $plan{templates}, 'nss:jdoe' );
sub _import_entry {
	my ( $self, $type, $entry, $plan, $who ) = @_;

	my $label = $self->_label( $type, $entry );
	my $key   = $self->_key( $type, $entry );
	my @rows  = $self->_rows($type);
	my $row   = first {
		my $row_entry = $self->_entry( $type, $_ );
		$self->_key( $type, $row_entry ) eq $key;
	} @rows;
	my $existing;
	if ( defined($row) ) {
		$existing = $self->_entry( $type, $row );
	}
	my $compared_to = $existing // $entry;
	my $wanted      = _pick_fields( $entry, keys( %{$compared_to} ) );
	if ( defined($existing) && _canonical($wanted) eq _canonical($existing) ) {
		$plan->{unchanged}++;
		return;
	}

	# A secret can only be created with a value, which the export does
	# not have.
	if ( $type eq 'secrets' && !defined($row) ) {
		push( @{ $plan->{skip} }, $label . ', which needs a value' );
		return;
	}

	eval {
		if ( $type eq 'slugs' || $type eq 'groups' ) {
			if ( !valid_name( $entry->{name} ) ) {
				die( 'not a valid name' . "\n" );
			}
			my $class = 'Group';
			if ( $type eq 'slugs' ) {
				$class = 'Slug';
			}
			if ( defined($row) ) {
				$row->update( { description => $entry->{description} } );
			} else {
				$self->{schema}->resultset($class)
					->create( { name => $entry->{name}, description => $entry->{description} } );
			}
		} elsif ( $type eq 'templates' ) {
			my $args = _pick_existing_fields(
				$entry, 'name',
				@Monitoring::Sneck::DangerNoodle::Templates::JOB_FIELDS,
				@Monitoring::Sneck::DangerNoodle::Templates::SIGN_FIELDS
			);
			my $values = $self->{templates}->clean_values( $args, $row );
			$self->{templates}->dependent_crons( $values, $row ) if defined($row);
			$self->{templates}->save( $values, $row, $who );
		} elsif ( $type eq 'crons' ) {
			my $args = _pick_existing_fields(
				$entry, 'name', 'template',
				@Monitoring::Sneck::DangerNoodle::Cron::CRON_FIELDS,
				@Monitoring::Sneck::DangerNoodle::Templates::JOB_FIELDS
			);
			my $values = $self->{cron}->clean_values( $args, $row );
			$self->{cron}->save( $values, $row, $who );
		} elsif ( $type eq 'acl' ) {
			$self->{schema}->resultset('ACL')->create( _acl_values($entry) );
		} elsif ( $type eq 'waivers' ) {
			my $args   = _pick_existing_fields( $entry, @WAIVER_FIELDS );
			my $values = $self->{waivers}->clean_values( $args, $row );
			$self->{waivers}->save( $values, $row, $who );
		} elsif ( $type eq 'vuln_exceptions' ) {
			my $args   = _pick_existing_fields( $entry, @EXCEPTION_FIELDS );
			my $values = $self->{vuln_exceptions}->clean_values( $args, $row );
			$self->{vuln_exceptions}->save( $values, $row, $who );
		} else {
			my $args   = _pick_existing_fields( $entry, qw(name description slugs groups instances) );
			my $values = $self->{secrets}->clean_values( $args, $row );
			$self->{secrets}->save( $values, $row, $who );
		}
		my $action = 'create';
		if ( defined($row) ) {
			$action = 'update';
		}
		push( @{ $plan->{$action} }, $label );
	};
	if ($EVAL_ERROR) {
		die( $type . ' "' . $label . '": ' . strip_error( $EVAL_ERROR, dbic_prefix => 1 ) );
	}

	return;
} ## end sub _import_entry

# _acl_values
#
# Checks a ACL entry being imported, the same as acl.create does.
#
# Args...
#   - entry :: The hash ref being imported.
#
# Returns a hash ref of the columns. Dies if not valid.
#
# Example...
#   _acl_values( { permission => 'job.list', nss_groups => ['ops'] } );
sub _acl_values {
	my ($entry) = @_;

	if ( !exists( $Monitoring::Sneck::DangerNoodle::ACL::PERMISSIONS{ $entry->{permission} // '' } ) ) {
		die( 'unknown permission "' . ( $entry->{permission} // '' ) . '"' . "\n" );
	}
	my %values = ( permission => $entry->{permission}, description => $entry->{description} );
	foreach my $key (qw(nss_users nss_groups slugs groups instances)) {
		$values{$key} = $entry->{$key} // [];
		if ( ref( $values{$key} ) ne 'ARRAY' ) {
			die( '"' . $key . '" must be a array of strings' . "\n" );
		}
		foreach my $item ( @{ $values{$key} } ) {
			my $is_string = 1;
			if ( !defined($item) ) {
				$is_string = 0;
			} elsif ( ref($item) ) {
				$is_string = 0;
			} elsif ( $item eq '' ) {
				$is_string = 0;
			}
			if ( !$is_string ) {
				die( '"' . $key . '" must be a array of strings' . "\n" );
			}
		} ## end foreach my $item ( @{ $values{$key} } )
		validate_patterns( $values{$key} ) if $key !~ /\Anss_/;
	} ## end foreach my $key (qw(nss_users nss_groups slugs groups instances))

	return \%values;
} ## end sub _acl_values

# _canonical
#
# Encodes a value as canonical JSON for comparing, with JSON booleans and
# numbers as strings, so 1 and true compare the same.
#
# Args...
#   - value :: Any value.
#
# Returns the JSON.
#
# Example...
#   _canonical( { a => JSON::true() } ) eq _canonical( { a => 1 } );    # true
sub _canonical {
	my ($value) = @_;

	return JSON->new->canonical(1)->allow_nonref->encode( _plain($value) );
}

# _plain
#
# Turns JSON booleans into 1 or 0 and other scalars into strings, through
# hashes and arrays, for _canonical.
#
# Args...
#   - value :: Any value.
#
# Returns a copy.
#
# Example...
#   _plain( [ JSON::false(), 3 ] );    # [ '0', '3' ]
sub _plain {
	my ($value) = @_;

	if ( ref($value) eq 'ARRAY' ) {
		my @plain_items = map { _plain($_) } @{$value};
		return \@plain_items;
	}
	if ( ref($value) eq 'HASH' ) {
		my %plain_hash;
		foreach my $key ( keys( %{$value} ) ) {
			$plain_hash{$key} = _plain( $value->{$key} );
		}
		return \%plain_hash;
	}
	if ( JSON::is_bool($value) ) {
		return '1' if $value;
		return '0';
	}
	return undef if !defined($value);
	return "$value";
} ## end sub _plain

# _pick_fields
#
# Copies the named fields out of a hash, for exporting a entry or
# comparing the fields that identify it. Fields the hash lacks are copied
# as undef.
#
# Args...
#   - hash :: Hash ref to copy from.
#   - fields :: List of the field names to copy.
#
# Returns...
#   A new hash ref with exactly those fields.
#
# Example...
#   _pick_fields( { name => 'www', description => 'web', id => 4 }, 'name', 'description' );
#   # { name => 'www', description => 'web' }
sub _pick_fields {
	my ( $hash, @fields ) = @_;

	my %picked;
	foreach my $field (@fields) {
		$picked{$field} = $hash->{$field};
	}

	return \%picked;
} ## end sub _pick_fields

# _pick_existing_fields
#
# Like _pick_fields, but skips fields the hash does not have, so a import
# entry only passes on the args it gives and the rest keep their current
# or default values.
#
# Args...
#   - hash :: Hash ref to copy from.
#   - fields :: List of the field names to copy.
#
# Returns...
#   A new hash ref of those fields that exist in the hash.
#
# Example...
#   _pick_existing_fields( { name => 'www' }, 'name', 'description' );
#   # { name => 'www' }
sub _pick_existing_fields {
	my ( $hash, @fields ) = @_;

	my %picked;
	foreach my $field (@fields) {
		next if !exists( $hash->{$field} );
		$picked{$field} = $hash->{$field};
	}

	return \%picked;
} ## end sub _pick_existing_fields

1;
