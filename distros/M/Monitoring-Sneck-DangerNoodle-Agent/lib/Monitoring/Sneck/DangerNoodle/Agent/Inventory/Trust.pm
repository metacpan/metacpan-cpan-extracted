package Monitoring::Sneck::DangerNoodle::Agent::Inventory::Trust;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                         qw(-no_match_vars);
use Digest::SHA                                     qw(sha256_base64);
use File::Slurp                                     qw(read_file);
use MIME::Base64                                    qw(decode_base64);
use Monitoring::Sneck::DangerNoodle::Agent::Signing qw();

=head1 NAME

Monitoring::Sneck::DangerNoodle::Agent::Inventory::Trust - the keys the agent trusts, and its settings

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Agent::Inventory::Trust;

    Monitoring::Sneck::DangerNoodle::Agent::Inventory::Trust::add(
        $report,
        allowed_signers => '/usr/local/etc/dangernoodle_allowed_signers',
        keyring         => $agent->keyring,
        settings        => { required_signatures => 2, file_paths => ['/etc/motd'], ... },
    );

=head1 DESCRIPTION

Reports what the agent goes by when checking signed jobs, and how it is
set up, as described in L<Monitoring::Sneck::DangerNoodle::Inventory/TRUST>.
This is only what the agent says of itself.

=head1 FUNCTIONS

=head2 add

Adds C<trust_keys>, each key that counts when checking signatures, and
C<agent_settings>, one row.

Each key has C<fingerprint>, its SHA256 fingerprint as C<ssh-keygen -l>
gives it, C<algorithm>, such as C<ssh-ed25519>, C<principals>, comma
separated, C<source>, C<allowed_signers> or C<keyring>, C<namespaces>,
C<valid_after> and C<valid_before>, as written in the file, such as
C<20270101Z>, C<cert_authority>, 1 or 0, and C<active>, 0 for the keys of
a keyring that has run out, else 1. Without C<allowed_signers> nothing
is checked, so there are none.

If C<allowed_signers> can not be read, C<trust_keys> is put in
C<skipped>, with the error in C<system.raw.errors.trust_keys>.

The settings are C<signing_enforced>, C<allowed_signers>, the path,
C<required_signatures>, C<unsigned_job_types>, C<job_types>, comma
separated, undef for all, C<file_paths>, a array, C<file_checks>,
C<signing_name>, C<keyring_job_id>, C<keyring_not_after>,
C<inventory>, a hash of the inventory settings as the agent took them,
by the names of L<Monitoring::Sneck::DangerNoodle::Agent::Inventory/collect>,
and C<versions>, what made the report.

- allowed_signers :: The allowed signers file, or undef if not set.

- keyring :: The installed keyring, as from
L<Monitoring::Sneck::DangerNoodle::Agent/keyring>, or undef.

- settings :: Hash ref of C<required_signatures>, C<unsigned_job_types>,
C<job_types>, C<file_paths>, C<file_checks>, C<signing_name>, and
C<inventory>, as the agent uses them. Without C<unsigned_job_types>,
the agent's default is reported, C<@DEFAULT_UNSIGNED_JOB_TYPES> of
L<Monitoring::Sneck::DangerNoodle::Agent::Signing>.

- versions :: Hash ref of what made the report, as from
L<System::InvAndConf/versions>, so the server can tell when its
sections differ. Default :: none

- now :: Seconds since the epoch, for tests. Default :: now

    add( $report, allowed_signers => undef, keyring => undef, settings => {} );

=cut

sub add {
	my ( $report, %opts ) = @_;

	my $settings        = $opts{settings} // {};
	my $allowed_signers = $opts{allowed_signers};
	$allowed_signers = undef if defined($allowed_signers) && $allowed_signers eq '';
	my $keyring = ref( $opts{keyring} ) eq 'HASH' ? $opts{keyring} : undef;
	my $now     = $opts{now} // time;

	if ( defined($allowed_signers) ) {
		my $text = read_file( $allowed_signers, err_mode => 'quiet' );
		if ( defined($text) ) {
			my @keys = map {
				{ %{$_}, source => 'allowed_signers', active => 1 }
			} @{ parse_allowed_signers($text) };
			if ( defined($keyring) ) {
				my $active
					= ( !defined( $keyring->{not_after} ) || $keyring->{not_after} >= $now ) ? 1 : 0;
				foreach my $key ( @{ $keyring->{keys} // [] } ) {
					my $parsed
						= parse_allowed_signers( ( $key->{user} // '' ) . ' ' . ( $key->{public_key} // '' ) . "\n" )
						->[0];
					next if !defined($parsed);
					my $until = $key->{valid_before};
					$until =~ s/[^0-9]//g if defined($until);
					push(
						@keys,
						{
							%{$parsed},
							namespaces   => undef,
							valid_before => defined($until) ? $until . 'Z' : undef,
							source       => 'keyring',
							active       => $active,
						}
					);
				} ## end foreach my $key ( @{ $keyring->{keys} // [] } )
			} ## end if ( defined($keyring) )
			$report->{trust_keys} = \@keys;
		} else {
			push( @{ $report->{skipped} }, 'trust_keys' );
			$report->{system}{raw}{errors}{trust_keys} = 'failed to read ' . $allowed_signers . ': ' . $OS_ERROR;
		}
	} else {
		$report->{trust_keys} = [];
	}

	my $job_types = $settings->{job_types};
	# The agent's default if not set, as that is what it goes by.
	my $unsigned_job_types = $settings->{unsigned_job_types}
		// [@Monitoring::Sneck::DangerNoodle::Agent::Signing::DEFAULT_UNSIGNED_JOB_TYPES];
	$report->{agent_settings} = [
		{
			signing_enforced    => defined($allowed_signers) ? 1 : 0,
			allowed_signers     => $allowed_signers,
			required_signatures => $settings->{required_signatures} // 1,
			unsigned_job_types  => join( ',', @{$unsigned_job_types} ),
			job_types           => ref($job_types) eq 'ARRAY' ? join( ',', @{$job_types} ) : undef,
			file_paths          => $settings->{file_paths} // [],
			file_checks         => $settings->{file_checks} ? 1 : 0,
			signing_name        => $settings->{signing_name},
			keyring_job_id      => defined($keyring) ? $keyring->{job_id}    : undef,
			keyring_not_after   => defined($keyring) ? $keyring->{not_after} : undef,
			inventory           => $settings->{inventory} // {},
			versions            => $opts{versions},
		}
	];

	return;
} ## end sub add

=head2 parse_allowed_signers

Parses a OpenSSH allowed signers file into a array ref of hash refs of
C<fingerprint>, C<algorithm>, C<principals>, C<namespaces>,
C<valid_after>, C<valid_before>, and C<cert_authority>, as for L</add>.
Lines that are not keys are skipped.

    parse_allowed_signers(qq{jdoe namespaces="dangernoodle-job" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI... jdoe\@laptop\n});
    # [ { fingerprint => 'SHA256:...', algorithm => 'ssh-ed25519', principals => 'jdoe',
    #     namespaces => 'dangernoodle-job', valid_after => undef, valid_before => undef, cert_authority => 0 } ]

=cut

sub parse_allowed_signers {
	my ($text) = @_;

	my @keys;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line =~ /\A\s*(?:#|\z)/;
		$line         =~ s/\A\s+//;
		next if $line !~ /\A(\S+)\s+(.*)\z/;
		my ( $principals, $rest ) = ( $1, $2 );
		# Options come before the key, quoted values possibly holding spaces.
		my %options;
		if ( $rest !~ /\A(?:ssh-|ecdsa-|sk-)/ ) {
			next if $rest !~ /\A((?:[^\s"]|"[^"]*")+)\s+(.*)\z/;
			my $options_text = $1;
			$rest = $2;
			while ( $options_text =~ /\G([A-Za-z-]+)(?:="([^"]*)")?,?/gc ) {
				$options{ lc($1) } = $2 // 1;
			}
		}
		next if $rest !~ /\A(\S+)\s+([A-Za-z0-9+\/]+=*)(?:\s|\z)/;
		my ( $algorithm, $blob ) = ( $1, $2 );
		my $decoded = decode_base64($blob);
		next if $decoded eq '';
		push(
			@keys,
			{
				fingerprint    => 'SHA256:' . sha256_base64($decoded),
				algorithm      => $algorithm,
				principals     => join( ',', sort( split( /,/, $principals ) ) ),
				namespaces     => $options{namespaces},
				valid_after    => $options{'valid-after'},
				valid_before   => $options{'valid-before'},
				cert_authority => $options{'cert-authority'} ? 1 : 0,
			}
		);
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return \@keys;
} ## end sub parse_allowed_signers

1;
