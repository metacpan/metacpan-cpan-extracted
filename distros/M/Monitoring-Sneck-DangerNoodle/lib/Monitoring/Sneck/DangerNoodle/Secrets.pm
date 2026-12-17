package Monitoring::Sneck::DangerNoodle::Secrets;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                 qw(-no_match_vars);
use Crypt::AuthEnc::GCM                     qw(gcm_encrypt_authenticate gcm_decrypt_verify);
use Crypt::PRNG                             qw(random_bytes);
use Encode                                  qw(decode);
use File::Slurp                             qw(read_file write_file);
use MIME::Base64                            qw(encode_base64 decode_base64);
use Monitoring::Sneck::DangerNoodle::Names  qw(valid_name strip_error);
use Monitoring::Sneck::DangerNoodle::Target qw(pattern_errors compile_patterns instance_matches);

=head1 NAME

Monitoring::Sneck::DangerNoodle::Secrets - secrets jobs can use without storing them in the job

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Secrets;

    my $secrets = Monitoring::Sneck::DangerNoodle::Secrets->new( schema => $schema, config => $dn->config );

    my $values = $secrets->clean_values( { name => 'db_password', groups => ['db'] } );
    $secrets->save( $values, undef, 'nss:jdoe', 'hunter2' );

    # a job using it
    my $details = { run => 'mysqldump ...', secret_env => { MYSQL_PWD => 'db_password' } };

=head1 DESCRIPTION

A secret is a named value, such as a password or a key file, that jobs
refer to by name. Job details take C<secret_env>, a map of env variable
names to secret names, and C<secret_files>, the same for file names.
Only the names are stored with the job, its history, and anything shown
by the CLI. The endpoint fills in the values when the agent picks up the
task, so they only ever leave the server in the pickup response.

Values are encrypted with AES-256-GCM, bound to the secret's ID, using
the key in C<secret_key_file>, so a copy of the database alone does not
give them away. The management daemon creates the key the first time a
secret is saved. The endpoint needs to read it too. Values are never
returned by any command.

The same key encrypts the signing payloads of jobs, via L</seal>.

A secret may be limited to instances by slug, group, and instance
patterns. A job may only use it if every instance it targets matches,
checked when the job is created and again at pickup.

Output is not scrubbed. A task printing a secret puts it in its output.

=head1 METHODS

=head2 new

Creates the object. Returns it. Dies if C<schema> or C<config> is
missing.

- schema :: A connected L<Monitoring::Sneck::DangerNoodle::Schema>.

- config :: The config hash ref from L<Monitoring::Sneck::DangerNoodle>.

    my $secrets = Monitoring::Sneck::DangerNoodle::Secrets->new( schema => $schema, config => $dn->config );

=cut

sub new {
	my ( $blank, %opts ) = @_;

	foreach my $required (qw(schema config)) {
		if ( !defined( $opts{$required} ) ) {
			die( '"' . $required . '" not specified' );
		}
	}

	my $self = {
		schema => $opts{schema},
		config => $opts{config},
	};
	bless $self;

	return $self;
} ## end sub new

=head2 find

Returns the Secret row with the name given. Dies if there is none.

    my $row = $secrets->find('db_password');

=cut

sub find {
	my ( $self, $name ) = @_;

	my $row = $self->{schema}->resultset('Secret')->find( { name => $name // '' }, { key => 'secrets_name_key' } );
	if ( !defined($row) ) {
		die( 'no secret named "' . ( $name // '' ) . '"' );
	}

	return $row;
} ## end sub find

=head2 clean_values

Validates the args for creating or editing a secret and returns a hash
ref of column values. Dies listing every problem.

The first arg is a hash ref with C<name>, and optionally C<description>
and C<slugs>, C<groups>, and C<instances> pattern arrays. The second is
the existing Secret row when editing, in which case keys not given keep
their current value.

    my $values = $secrets->clean_values( { name => 'db_password', groups => ['db'] } );

=cut

sub clean_values {
	my ( $self, $args, $row ) = @_;

	if ( ref($args) ne 'HASH' ) {
		die('args must be a hash');
	}

	my %values = ( slugs => [], groups => [], instances => [] );
	if ( defined($row) ) {
		%values = ();
		foreach my $column (qw(name description slugs groups instances)) {
			$values{$column} = $row->get_column($column);
		}
	}
	foreach my $key (qw(name description slugs groups instances)) {
		$values{$key} = $args->{$key} if exists( $args->{$key} );
	}

	my @errors;
	if ( !valid_name( $values{name} ) ) {
		push( @errors, 'secret name "' . ( $values{name} // '' ) . '" is not valid' );
	} else {
		my $existing
			= $self->{schema}->resultset('Secret')->find( { name => $values{name} }, { key => 'secrets_name_key' } );
		if ( defined($existing) && ( !defined($row) || $existing->id != $row->id ) ) {
			push( @errors, 'a secret named "' . $values{name} . '" already exists' );
		}
	}
	if ( defined( $values{description} ) && ref( $values{description} ) ) {
		push( @errors, '"description" must be a string' );
	}
	push( @errors, pattern_errors( \%values, [qw(slugs groups instances)] ) );

	if ( defined( $errors[0] ) ) {
		die( join( "\n", @errors ) );
	}

	return \%values;
} ## end sub clean_values

=head2 save

Creates or updates a secret. Returns the row.

- values :: Hash ref from L</clean_values>.

- row :: The existing Secret row to update, or undef to create one.

- who :: Who made the change, for C<created_by> and history.

- value :: The value as bytes. Required when creating. When editing,
undef keeps the current value.

    my $row = $secrets->save( $values, undef, 'nss:jdoe', $password );

=cut

sub save {
	my ( $self, $values, $row, $who, $value ) = @_;

	if ( !defined($row) && !defined($value) ) {
		die('a new secret needs a value');
	}
	my $key;
	if ( defined($value) ) {
		$key = $self->_key(1);
	}

	my $schema = $self->{schema};
	$schema->txn_by(
		$who,
		sub {
			my %columns = %{$values};
			$columns{value_mtime} = \'now()' if defined($value);
			if ( defined($row) ) {
				$row->update( \%columns );
			} else {
				$columns{created_by} = $who;
				$row = $schema->resultset('Secret')->create( \%columns );
			}
			if ( defined($value) ) {
				$schema->resultset('SecretValue')
					->update_or_create( { secret_id => $row->id, value => _encrypt( $key, $row->id, $value ) } );
			}
		}
	);
	$row->discard_changes;

	return $row;
} ## end sub save

=head2 remove

Deletes a secret. Jobs still naming it fail at pickup. Returns nothing.

- row :: The Secret row to delete.

- who :: Who is deleting it, such as C<nss:jdoe>, for the history.

    $secrets->remove( $row, 'nss:jdoe' );

=cut

sub remove {
	my ( $self, $row, $who ) = @_;

	$self->{schema}->remove_row( $row, $who );

	return;
} ## end sub remove

=head2 check_use

Checks the secrets named in the job details exist and may be used on
every instance given. Dies listing every problem. Does nothing if the details
name no secrets.

- details :: Job details hash ref.

- instances :: Array ref of instance hash refs, as from
L<Monitoring::Sneck::DangerNoodle::Jobs/instances>.

    $secrets->check_use( $details, $matched );

=cut

sub check_use {
	my ( $self, $details, $instances ) = @_;

	return $self->check_names( [ secret_names($details) ], $instances );
}

=head2 check_names

Checks secrets exist and may be used on every instance given, for
secrets named outside job details, such as a CMDB system's
C<password_hash_secret>. Dies listing every problem.

- names :: Array ref of secret names.

- instances :: Array ref of instance hash refs, as from
L<Monitoring::Sneck::DangerNoodle::Jobs/instances>.

    $secrets->check_names( ['jdoe_password'], [$instance] );

=cut

sub check_names {
	my ( $self, $names, $instances ) = @_;

	my @errors;
	foreach my $name ( @{$names} ) {
		my $row = $self->{schema}->resultset('Secret')->find( { name => $name }, { key => 'secrets_name_key' } );
		if ( !defined($row) ) {
			push( @errors, 'no secret named "' . $name . '"' );
			next;
		}
		my @outside;
		foreach my $instance ( @{$instances} ) {
			next if _in_scope( $row, $instance );
			push( @outside, $instance->{full_name} );
		}
		if ( defined( $outside[0] ) ) {
			push( @errors, 'secret "' . $name . '" may not be used on: ' . join( ', ', @outside ) );
		}
	} ## end foreach my $name ( @{$names} )

	if ( defined( $errors[0] ) ) {
		die( join( "\n", @errors ) );
	}

	return;
} ## end sub check_names

=head2 value_for

Returns the value of one secret, as bytes, for the pickup response, such
as a CMDB system's C<password_hash_secret>. Dies if it is missing, may
not be used on the instance, or cannot be decrypted.

- name :: The secret's name.

- instance :: The instance hash ref, as from
L<Monitoring::Sneck::DangerNoodle::Jobs/instances>.

    my $hash = $secrets->value_for( 'jdoe_password', $instance );

=cut

sub value_for {
	my ( $self, $name, $instance ) = @_;

	$self->check_names( [$name], [$instance] );
	my $row    = $self->find($name);
	my $stored = $row->secret_value;
	if ( !defined($stored) ) {
		die( 'secret "' . $name . '" has no value' );
	}
	my $value = _decrypt( $self->_key(0), $row->id, $stored->value );
	if ( !defined($value) ) {
		die( 'secret "' . $name . '" could not be decrypted, is secret_key_file the right key?' );
	}

	return $value;
} ## end sub value_for

=head2 resolve

Fills in the secrets named in the job details, for the pickup response.
Returns a new hash ref of details with C<secret_env> merged into C<env>,
C<secret_files> into C<files> as base64, and the two C<secret_*> keys
removed. For a multi job, each step's details are filled in. Dies if a
secret is missing, may not be used on the instance, or cannot be
decrypted.

- details :: Job details hash ref.

- instance :: The instance hash ref, as from
L<Monitoring::Sneck::DangerNoodle::Jobs/instances>.

    my $details = $secrets->resolve( $job->job_details, $instance );

=cut

sub resolve {
	my ( $self, $details, $instance ) = @_;

	if ( ref( $details->{steps} ) eq 'ARRAY' ) {
		my %resolved = %{$details};
		my @resolved_steps;
		foreach my $step ( @{ $details->{steps} } ) {
			my %resolved_step = %{$step};
			my $step_details  = $step->{details} // {};
			$resolved_step{details} = $self->resolve( $step_details, $instance );
			push( @resolved_steps, \%resolved_step );
		}
		$resolved{steps} = \@resolved_steps;
		return \%resolved;
	} ## end if ( ref( $details->{steps} ) eq 'ARRAY' )

	my %resolved = %{ $details // {} };
	my $env      = delete( $resolved{secret_env} )   // {};
	my $files    = delete( $resolved{secret_files} ) // {};
	if ( !%{$env} && !%{$files} ) {
		return \%resolved;
	}

	$self->check_use( $details, [$instance] );
	my $key = $self->_key(0);

	my %values;
	foreach my $name ( secret_names($details) ) {
		my $row    = $self->find($name);
		my $stored = $row->secret_value;
		if ( !defined($stored) ) {
			die( 'secret "' . $name . '" has no value' );
		}
		$values{$name} = _decrypt( $key, $row->id, $stored->value );
		if ( !defined( $values{$name} ) ) {
			die( 'secret "' . $name . '" could not be decrypted, is secret_key_file the right key?' );
		}
	} ## end foreach my $name ( secret_names($details) )

	if ( %{$env} ) {
		my $plain_env = $resolved{env} // {};
		$resolved{env} = { %{$plain_env} };
		foreach my $variable ( keys( %{$env} ) ) {
			$resolved{env}{$variable} = decode( 'UTF-8', $values{ $env->{$variable} } );
		}
	}
	if ( %{$files} ) {
		my $plain_files = $resolved{files} // {};
		$resolved{files} = { %{$plain_files} };
		foreach my $file_name ( keys( %{$files} ) ) {
			$resolved{files}{$file_name} = encode_base64( $values{ $files->{$file_name} }, '' );
		}
	}

	return \%resolved;
} ## end sub resolve

=head2 values_for

Returns the values of the secrets named in the job details, as a hash
ref of C<env>, variable names to the values as text, and C<files>, file
names to the values in base64, the same as L</resolve> fills in. Unlike
it, this does not check what instances they may be used on, so it is
only for hashing them, such as when signing a cron. For a multi job the
names are C<STEP/NAME>, matching how they are pinned. Dies if one is
missing or cannot be decrypted.

    my $values = $secrets->values_for( { secret_env => { DB_PASS => 'db_password' } } );
    # { env => { DB_PASS => 'hunter2' }, files => {} }

=cut

sub values_for {
	my ( $self, $details ) = @_;

	my %values = ( env => {}, files => {} );
	if ( ref( $details->{steps} ) eq 'ARRAY' ) {
		foreach my $step ( @{ $details->{steps} } ) {
			next if ref($step) ne 'HASH';
			my $step_values = $self->values_for( $step->{details} // {} );
			foreach my $kind ( 'env', 'files' ) {
				foreach my $item_name ( keys( %{ $step_values->{$kind} } ) ) {
					$values{$kind}{ $step->{name} . '/' . $item_name } = $step_values->{$kind}{$item_name};
				}
			}
		}
		return \%values;
	} ## end if ( ref( $details->{steps} ) eq 'ARRAY' )
	my $env   = {};
	my $files = {};
	if ( ref( $details->{secret_env} ) eq 'HASH' ) {
		$env = $details->{secret_env};
	}
	if ( ref( $details->{secret_files} ) eq 'HASH' ) {
		$files = $details->{secret_files};
	}
	if ( !%{$env} && !%{$files} ) {
		return \%values;
	}

	my $key = $self->_key(0);
	my %raw;
	foreach my $name ( secret_names($details) ) {
		my $row    = $self->find($name);
		my $stored = $row->secret_value;
		if ( !defined($stored) ) {
			die( 'secret "' . $name . '" has no value' );
		}
		$raw{$name} = _decrypt( $key, $row->id, $stored->value );
		if ( !defined( $raw{$name} ) ) {
			die( 'secret "' . $name . '" could not be decrypted, is secret_key_file the right key?' );
		}
	} ## end foreach my $name ( secret_names($details) )
	foreach my $variable ( keys( %{$env} ) ) {
		$values{env}{$variable} = decode( 'UTF-8', $raw{ $env->{$variable} } );
	}
	foreach my $file_name ( keys( %{$files} ) ) {
		$values{files}{$file_name} = encode_base64( $raw{ $files->{$file_name} }, '' );
	}

	return \%values;
} ## end sub values_for

=head2 seal

Encrypts something else kept in the database with the same key, such as
the signing payload of a job, bound to a label so it cannot be passed
off as anything else. Creates the key if there is none yet. Returns the
stored string.

- label :: What it is, such as C<payload 42>.

- value :: The value as bytes.

    my $stored = $secrets->seal( 'payload 42', $payload );

=cut

sub seal {
	my ( $self, $label, $value ) = @_;

	return _gcm_encrypt( $self->_key(1), 'dangernoodle ' . $label, $value );
}

=head2 unseal

Undoes L</seal>. Dies if it cannot be decrypted, such as with the wrong
key or label.

    my $payload = $secrets->unseal( 'payload 42', $stored );

=cut

sub unseal {
	my ( $self, $label, $stored ) = @_;

	my $value = _gcm_decrypt( $self->_key(0), 'dangernoodle ' . $label, $stored );
	if ( !defined($value) ) {
		die( 'the ' . $label . ' could not be decrypted, is secret_key_file the right key?' );
	}

	return $value;
} ## end sub unseal

=head1 FUNCTIONS

=head2 secret_names

Returns the sorted, unique secret names job details refer to, those
of the steps of a multi job included.

    my @names = secret_names( { secret_env => { A => 'one' }, secret_files => { 'id_ed25519' => 'two' } } );
    # ( 'one', 'two' )

=cut

sub secret_names {
	my ($details) = @_;

	my %names;
	foreach my $key (qw(secret_env secret_files)) {
		next if ref( $details->{$key} ) ne 'HASH';
		foreach my $name ( values( %{ $details->{$key} } ) ) {
			$names{$name} = 1;
		}
	}
	if ( ref( $details->{steps} ) eq 'ARRAY' ) {
		foreach my $step ( @{ $details->{steps} } ) {
			next if ref($step) ne 'HASH';
			my @step_names = secret_names( $step->{details} // {} );
			foreach my $name (@step_names) {
				$names{$name} = 1;
			}
		}
	}

	my @sorted = sort( keys(%names) );

	return @sorted;
} ## end sub secret_names

# _in_scope
#
# Checks if a secret may be used on a instance.
#
# Args...
#   - row :: The Secret row.
#   - instance :: The instance hash ref, as from
#     Monitoring::Sneck::DangerNoodle::Jobs->instances.
#
# Returns 1 if every scope pattern list given matches, or none were
# given, otherwise 0.
#
# Example...
#   _in_scope( $row, { slug => 'www', group => 'db', groups => [], instance => 'db-01' } );
sub _in_scope {
	my ( $row, $instance ) = @_;

	my %compiled;
	foreach my $column (qw(slugs groups instances)) {
		$compiled{$column} = compile_patterns( $row->get_column($column) );
	}

	return instance_matches( \%compiled, $instance );
} ## end sub _in_scope

# _key
#
# Reads the encryption key from secret_key_file, a hex string of 32
# bytes, creating it if asked to and it does not exist.
#
# Args...
#   - create :: If true, a missing key file is created, mode 0640.
#
# Returns the key as 32 raw bytes. Dies if it can not be read, created,
# or is not a 64 character hex string.
#
# Example...
#   my $key = $self->_key(1);
sub _key {
	my ( $self, $create ) = @_;

	my $file = $self->{config}{secret_key_file};
	if ( !-e $file && $create ) {
		my $old_umask = umask(0137);
		my $written   = write_file(
			$file,
			{ atomic => 1, perms => oct('0640'), err_mode => 'quiet' },
			unpack( 'H*', random_bytes(32) ) . "\n"
		);
		umask($old_umask);
		if ( !$written ) {
			die( 'failed to create the secret key file "' . $file . '": ' . $OS_ERROR );
		}
	} ## end if ( !-e $file && $create )

	my $hex = read_file( $file, err_mode => 'quiet' );
	if ( !defined($hex) ) {
		die( 'failed to read the secret key file "' . $file . '"' );
	}
	$hex =~ s/\s+//g;
	if ( $hex !~ /\A[0-9a-fA-F]{64}\z/ ) {
		die( 'the secret key file "' . $file . '" must hold 64 hex characters' );
	}

	return pack( 'H*', $hex );
} ## end sub _key

# _encrypt
#
# Encrypts a value with AES-256-GCM, bound to the secret's ID.
#
# Args...
#   - key :: 32 raw bytes, from _key.
#   - secret_id :: The secret's ID.
#   - value :: The value as bytes.
#
# Returns a string of 'v1:' then the base64 nonce, ciphertext, and tag,
# joined by ':'.
#
# Example...
#   my $stored = _encrypt( $key, 4, 'hunter2' );
sub _encrypt {
	my ( $key, $secret_id, $value ) = @_;

	return _gcm_encrypt( $key, 'dangernoodle secret ' . $secret_id, $value );
}

# _decrypt
#
# Undoes _encrypt.
#
# Args...
#   - key :: 32 raw bytes, from _key.
#   - secret_id :: The secret's ID it was encrypted for.
#   - stored :: The string from _encrypt.
#
# Returns the value as bytes, or undef if it fails to verify, such as
# with the wrong key or secret ID.
#
# Example...
#   my $value = _decrypt( $key, 4, $stored );
sub _decrypt {
	my ( $key, $secret_id, $stored ) = @_;

	return _gcm_decrypt( $key, 'dangernoodle secret ' . $secret_id, $stored );
}

# _gcm_encrypt
#
# Encrypts a value with AES-256-GCM, bound to the label given as the
# associated data.
#
# Args...
#   - key :: 32 raw bytes, from _key.
#   - label :: The associated data, such as 'dangernoodle secret 4'.
#   - value :: The value as bytes.
#
# Returns a string of 'v1:' then the base64 nonce, ciphertext, and tag,
# joined by ':'.
#
# Example...
#   my $stored = _gcm_encrypt( $key, 'dangernoodle payload 42', $payload );
sub _gcm_encrypt {
	my ( $key, $label, $value ) = @_;

	my $nonce      = random_bytes(12);
	my @encrypted  = gcm_encrypt_authenticate( 'AES', $key, $nonce, $label, $value );
	my $ciphertext = $encrypted[0];
	my $tag        = $encrypted[1];

	my $encoded_nonce      = encode_base64( $nonce,      '' );
	my $encoded_ciphertext = encode_base64( $ciphertext, '' );
	my $encoded_tag        = encode_base64( $tag,        '' );

	return join( ':', 'v1', $encoded_nonce, $encoded_ciphertext, $encoded_tag );
} ## end sub _gcm_encrypt

# _gcm_decrypt
#
# Undoes _gcm_encrypt.
#
# Args...
#   - key :: 32 raw bytes, from _key.
#   - label :: The associated data it was encrypted with.
#   - stored :: The string from _gcm_encrypt.
#
# Returns the value as bytes, or undef if it fails to verify, such as
# with the wrong key or label.
#
# Example...
#   my $payload = _gcm_decrypt( $key, 'dangernoodle payload 42', $stored );
sub _gcm_decrypt {
	my ( $key, $label, $stored ) = @_;

	my @parts   = split( /:/, $stored // '' );
	my $version = shift(@parts) // '';
	if ( $version ne 'v1' ) {
		return undef;
	}
	if ( scalar(@parts) != 3 ) {
		return undef;
	}
	my $nonce      = decode_base64( $parts[0] );
	my $ciphertext = decode_base64( $parts[1] );
	my $tag        = decode_base64( $parts[2] );

	return gcm_decrypt_verify( 'AES', $key, $nonce, $label, $ciphertext, $tag );
} ## end sub _gcm_decrypt

1;
