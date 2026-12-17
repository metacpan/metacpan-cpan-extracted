package Monitoring::Sneck::DangerNoodle::Signing;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use Crypt::JSON::Sign;
use Digest::SHA  qw(sha256_hex);
use Encode       qw(encode);
use MIME::Base64 qw(decode_base64);
use Crypt::PRNG  qw(random_bytes);
use List::Util   qw(any uniq);

=head1 NAME

Monitoring::Sneck::DangerNoodle::Signing - signed jobs via OpenSSH signatures

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Signing;

    my $payload = Monitoring::Sneck::DangerNoodle::Signing::payload(
        job_id      => 42,
        job_type    => 'shell',
        job_details => { run => 'uptime', secret_env => { DB_PASS => 'db_password' } },
        targets     => [ 'www:web:web-01', 'www:web:web-02' ],
        not_before  => 1792000000,
        not_after   => 1792086400,
        salt        => $salt,
        server_data => {
            'www:web:web-01' => { env => { DB_PASS => '9f86d0...' }, files => {} },
            'www:web:web-02' => { env => { DB_PASS => '9f86d0...' }, files => {} },
        },
    );

    my $document  = Crypt::JSON::Sign->new(
        payload_json => $payload,
        namespace    => $Monitoring::Sneck::DangerNoodle::Signing::NAMESPACE
    );
    my $signature = $document->sign( $document->agent_key );

=head1 DESCRIPTION

Jobs are signed with C<ssh-keygen -Y sign>, by a key held in ssh-agent,
so the private key never has to be on the machine the CLI runs on, and
hardware keys and keys kept in a password manager work. A key file on
disk can be used instead when there is no agent. Agents check them against a
C<allowed_signers> file of their own, so the server can never hand out
trust. See the agent docs for that side.

The signing and checking itself is done by L<Crypt::JSON::Sign>. This
module has what is particular to DangerNoodle, the payload, the hashes
pinning what the server fills in, and counting signers.

When a job is created, its payload is built once as a JSON string and
stored as is, encrypted with the secret key. Signatures are made over
that exact string, and agents check them against it before decoding it,
so nothing ever has to be serialized the same way twice.

The payload is ASCII only, non-ASCII characters being escaped, with its
keys sorted. It has the keys below.

- version :: 1.

- job_id :: The job ID.

- job_type :: The job type.

- job_details :: The details as given, before secrets and CMDB configs
are filled in. Secrets are only named.

- targets :: Sorted array of the full names of every instance the job
has a task for.

- not_before, not_after :: The window the job may run in, as seconds
since the epoch.

- salt :: 64 random hex characters, for the hashes below.

- server_data :: A hash of each target's full name to what the server
fills in for it, the secret values and CMDB configs, as of when the job
was created. Each is a hash with C<env> and C<files>, maps of variable
and file names to their digests, as made by L</value_hash>. Nothing
else may be filled in.

The namespaces signatures are made under keep one kind from passing for
another. Pass the right one to L<Crypt::JSON::Sign/new> when signing or
checking.

- $NAMESPACE :: C<dangernoodle-job>, for jobs, crons, and templates.

- $KEY_NAMESPACE :: C<dangernoodle-key>, for proving a key is held when
adding or removing it, see L<Monitoring::Sneck::DangerNoodle::Keys>.

- $EVIDENCE_NAMESPACE :: C<dangernoodle-evidence>, for evidence
documents, see L<Monitoring::Sneck::DangerNoodle::Evidence>.

=head1 FUNCTIONS

=cut

# Namespace jobs, crons, and templates are signed under.
our $NAMESPACE = q{dangernoodle-job};

# Namespace proofs of holding a key are signed under.
our $KEY_NAMESPACE = q{dangernoodle-key};

# Namespace evidence documents are signed under.
our $EVIDENCE_NAMESPACE = q{dangernoodle-evidence};

# Version of the payload format.
our $PAYLOAD_VERSION = 1;

=head2 payload

Builds the payload string. Takes the keys listed under L</DESCRIPTION>,
other than version. Targets are sorted and duplicates dropped.

    my $payload = payload( job_id => 42, job_type => 'inventory', job_details => {}, targets => ['www:web:web-01'],
        not_before => 1792000000, not_after => 1792086400, salt => $salt, server_data => {} );

=cut

sub payload {
	my (%values) = @_;

	my @target_strings;
	my $given_targets = $values{targets} // [];
	foreach my $target ( @{$given_targets} ) {
		push( @target_strings, '' . $target );
	}
	my @sorted_targets = sort(@target_strings);
	my @unique_targets = uniq(@sorted_targets);

	my %payload = (
		version     => $PAYLOAD_VERSION,
		job_id      => $values{job_id} + 0,
		job_type    => '' . $values{job_type},
		job_details => $values{job_details} // {},
		targets     => \@unique_targets,
		not_before  => int( $values{not_before} ),
		not_after   => int( $values{not_after} ),
		salt        => '' . $values{salt},
		server_data => $values{server_data} // {},
	);

	return Crypt::JSON::Sign->encode( \%payload );
} ## end sub payload

=head2 new_salt

Returns a new salt, 64 random hex characters.

    my $salt = new_salt();

=cut

sub new_salt {
	return unpack( 'H*', random_bytes(32) );
}

=head2 value_hash

Returns the SHA-256 hex hash of a value the server fills in. It is of
the salt, the kind, the name, and the value as bytes, joined by NUL
characters. Env values are taken as text and hashed as UTF-8. File
values are hashed as the decoded bytes, not the base64.

- salt :: The payload's salt.

- kind :: C<env> or C<files>.

- name :: The variable or file name.

- value :: The env value as text, or the file as base64.

    my $hash = value_hash( $salt, 'env', 'DB_PASS', 'hunter2' );

=cut

sub value_hash {
	my ( $salt, $kind, $name, $value ) = @_;

	my $bytes;
	if ( $kind eq 'files' ) {
		$bytes = decode_base64( $value // '' );
	} else {
		$bytes = encode( 'UTF-8', '' . ( $value // '' ) );
	}

	return sha256_hex( join( "\0", $salt, $kind, $name, $bytes ) );
} ## end sub value_hash

=head2 server_data_hashes

Works out what the server filled in for an instance and hashes it.
Those are the env variables and files in the details handed out that
are not in the job details as given. Returns a hash ref with C<env> and
C<files>, maps of names to their L</value_hash>. For a multi job, those
of each step are named C<STEP/NAME>, from the step's details.

- salt :: The payload's salt.

- details :: The job details as given.

- delivered :: The job details as handed out, after secrets and CMDB
configs were filled in.

    my $hashes = server_data_hashes( $salt, $job->job_details, $delivered );
    # { env => { DB_PASS => '9f86d0...' }, files => { 'cmdb.json' => 'a3c4...' } }

=cut

sub server_data_hashes {
	my ( $salt, $details, $delivered ) = @_;

	my %hashes = ( env => {}, files => {} );
	if ( ref( $delivered->{steps} ) eq 'ARRAY' ) {
		my %given_steps;
		if ( ref( $details->{steps} ) eq 'ARRAY' ) {
			foreach my $given_step ( @{ $details->{steps} } ) {
				next if ref($given_step) ne 'HASH';
				my $given_name = $given_step->{name} // '';
				$given_steps{$given_name} = $given_step;
			}
		}
		foreach my $step ( @{ $delivered->{steps} } ) {
			next if ref($step) ne 'HASH';
			my $name  = $step->{name}                // '';
			my $given = $given_steps{$name}{details} // {};
			foreach my $kind ( 'env', 'files' ) {
				my %filled;
				if ( ref( $step->{details}{$kind} ) eq 'HASH' ) {
					%filled = %{ $step->{details}{$kind} };
				}
				my $given_kind = $given->{$kind};
				foreach my $item ( keys(%filled) ) {
					if ( ref($given_kind) eq 'HASH' ) {
						next if exists( $given_kind->{$item} );
					}
					my $pinned = $name . '/' . $item;
					$hashes{$kind}{$pinned} = value_hash( $salt, $kind, $pinned, $filled{$item} );
				}
			} ## end foreach my $kind ( 'env', 'files' )
		} ## end foreach my $step ( @{ $delivered->{steps} } )
		return \%hashes;
	} ## end if ( ref( $delivered->{steps} ) eq 'ARRAY')
	foreach my $kind ( 'env', 'files' ) {
		my %given;
		my %filled;
		if ( ref( $details->{$kind} ) eq 'HASH' ) {
			%given = %{ $details->{$kind} };
		}
		if ( ref( $delivered->{$kind} ) eq 'HASH' ) {
			%filled = %{ $delivered->{$kind} };
		}
		foreach my $name ( keys(%filled) ) {
			next if exists( $given{$name} );
			$hashes{$kind}{$name} = value_hash( $salt, $kind, $name, $filled{$name} );
		}
	} ## end foreach my $kind ( 'env', 'files' )

	return \%hashes;
} ## end sub server_data_hashes

=head2 server_data_changes

Compares the hashes of what is being filled in for an instance with those
signed. Returns a list of what differs, empty if nothing.

- signed :: The instance's entry in the payload's C<server_data>, a
hash ref with C<env> and C<files>.

- hashes :: The same for what is being filled in now, as from
L</server_data_hashes>.

    my @changed = server_data_changes( $signed->{server_data}{'www:web:web-01'}, $hashes );
    # ( 'env DB_PASS changed' )

=cut

sub server_data_changes {
	my ( $signed, $hashes ) = @_;

	my @changes;
	foreach my $kind ( 'env', 'files' ) {
		my %expected;
		my %got;
		if ( ref( $signed->{$kind} ) eq 'HASH' ) {
			%expected = %{ $signed->{$kind} };
		}
		if ( ref( $hashes->{$kind} ) eq 'HASH' ) {
			%got = %{ $hashes->{$kind} };
		}
		foreach my $name ( sort( keys(%expected) ) ) {
			if ( !exists( $got{$name} ) ) {
				push( @changes, $kind . ' ' . $name . ' is missing' );
			} elsif ( $got{$name} ne $expected{$name} ) {
				push( @changes, $kind . ' ' . $name . ' changed' );
			}
		}
		foreach my $name ( sort( keys(%got) ) ) {
			next if exists( $expected{$name} );
			push( @changes, $kind . ' ' . $name . ' was not signed' );
		}
	} ## end foreach my $kind ( 'env', 'files' )

	return @changes;
} ## end sub server_data_changes

=head2 count

Returns how many signers a job's signatures count as. If every one was
checked against an allowed signers file, that is how many different
principals they were verified as, otherwise the number of signatures,
since each must be from a different user.

    my $signers = count( $job->signing );

=cut

sub count {
	my ($signing) = @_;

	my @entries = @{ $signing // [] };
	return 0 if !defined( $entries[0] );
	my $any_unchecked = any { ref( $_->{principals} ) ne 'ARRAY' } @entries;
	return scalar(@entries) if $any_unchecked;

	my %principals;
	foreach my $entry (@entries) {
		foreach my $principal ( @{ $entry->{principals} } ) {
			$principals{$principal} = 1;
		}
	}

	return scalar( keys(%principals) );
} ## end sub count

1;
