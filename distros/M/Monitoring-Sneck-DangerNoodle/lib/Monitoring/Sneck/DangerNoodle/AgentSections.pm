package Monitoring::Sneck::DangerNoodle::AgentSections;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;

=head1 NAME

Monitoring::Sneck::DangerNoodle::AgentSections - the inventory sections of the DangerNoodle agent's own state

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::AgentSections;

    my $sections = \%Monitoring::Sneck::DangerNoodle::AgentSections::SECTIONS;

=head1 DESCRIPTION

Every other inventory section comes from the System::InvAndConf areas
installed, see L<System::InvAndConf/Sections>. These are the agent's
own state, its settings, the files under its C<file_paths>, the keys it
trusts, and its config units and their drift, which no
System::InvAndConf area collects. C<%SECTIONS> defines them the same
way, and L<Monitoring::Sneck::DangerNoodle::Inventory> takes them with
the rest.

=cut

our %SECTIONS = (
	managed_files => {
		index  => ['sha256'],
		fields => {
			path        => 'text',
			sha256      => 'text',
			size        => 'bigint',
			mode        => 'text',
			owner       => 'text',
			owner_group => 'text',
		},
		key => ['path'],
		max => 50000,
	},
	config_units => {
		index  => ['job_type'],
		fields => {
			unit         => 'text',
			job_type     => 'text',
			module       => 'text',
			drift_sha256 => 'hex_digest',
			drift_error  => 'text',
		},
		key => ['unit'],
		max => 256,
	},
	unit_drift => {
		fields => {
			unit => 'text',
			item => 'text',
			why  => 'text',
		},
		key => [qw(unit item)],
	},
	trust_keys => {
		index => ['fingerprint'],
		find  => ['fingerprint'],
		# principals keep their case, as user names may have it.
		fields => {
			fingerprint    => 'text',
			algorithm      => 'text',
			principals     => 'list_exact',
			source         => 'text',
			namespaces     => 'text',
			valid_after    => 'text',
			valid_before   => 'text',
			cert_authority => 'boolean',
			active         => 'boolean',
		},
		key => [qw(source fingerprint principals)],
		max => 4096,
	},
	agent_settings => {
		fields => {
			signing_enforced    => 'boolean',
			allowed_signers     => 'text',
			required_signatures => 'bigint',
			unsigned_job_types  => 'list',
			job_types           => 'list',
			file_paths          => 'json',
			file_checks         => 'boolean',
			signing_name        => 'text',
			keyring_job_id      => 'bigint',
			keyring_not_after   => 'bigint',
			inventory           => 'json',
			versions            => 'json',
		},
		# There is only ever the one.
		key => [],
		max => 1,
	},
);

1;
