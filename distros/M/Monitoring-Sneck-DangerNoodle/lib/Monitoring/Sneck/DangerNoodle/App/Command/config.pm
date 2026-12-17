package Monitoring::Sneck::DangerNoodle::App::Command::config;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use JSON;
use File::Slurp qw(read_file write_file);
use Monitoring::Sneck::DangerNoodle::App -command;

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Command::config - export and import the DangerNoodle setup

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    dangernoodle config export [-o <file>] [--only <type>]
    dangernoodle config import <file> [--replace] [--dry-run] [--only <type>]

=head1 DESCRIPTION

export prints the setup as JSON, or writes it to the -o file. It covers
slugs, groups, templates, crons, ACL entries, unexpired waivers and
vulnerability exceptions, and secrets without their values. import
creates or updates everything in the file. With --replace, what is not
in the file is deleted too, for the types in it. It all happens in one
transaction, so nothing changes if any of it fails. --dry-run shows what
would change, after checking it all the same way.

--only limits both to the types given, more than once or comma
separated: slugs, groups, templates, crons, acl, waivers,
vuln_exceptions, or secrets.

Secrets in the file that do not exist yet are skipped, as their values
are never exported. Create those with C<dangernoodle secret create>.
Instances are not part of it, as agents register themselves.

Both need an admin user. See L<Monitoring::Sneck::DangerNoodle::Export>.

    dangernoodle config export -o dangernoodle.json
    dangernoodle config import dangernoodle.json --replace --dry-run

=cut

sub abstract { return 'export and import the setup' }

sub usage_desc { return '%c config <export|import> [file] %o' }

sub opt_spec {
	return (
		[ 'output|o=s', 'file to write the export to, for export' ],
		[ 'only=s@',    'types to limit it to' ],
		[ 'replace',    'delete what is not in the file, for import' ],
		[ 'dry-run',    'only show what would change, for import' ],
	);
}

sub actions {
	return {
		export => 'action_export',
		import => 'action_import',
	};
}

# See option_actions in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_actions {
	return {
		output    => ['export'],
		only      => [ 'export', 'import' ],
		replace   => ['import'],
		'dry-run' => ['import'],
	};
}

# See option_values in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_values {
	require Monitoring::Sneck::DangerNoodle::Export;

	return { only => [@Monitoring::Sneck::DangerNoodle::Export::TYPES] };
}

sub action_export {
	my ( $self, $opt ) = @_;

	my $data = $self->call( 'config.export', { types => $self->split_list( $opt->{only} ) } );
	# The file is UTF-8 bytes, standard output text it encodes itself.
	if ( defined( $opt->{output} ) ) {
		write_file(
			$opt->{output},
			{ binmode => ':raw', err_mode => 'quiet' },
			JSON->new->utf8->canonical(1)->pretty->encode($data)
		) or die( 'failed to write "' . $opt->{output} . '"' . "\n" );
	} else {
		print JSON->new->canonical(1)->pretty->encode($data);
	}

	return;
} ## end sub action_export

sub action_import {
	my ( $self, $opt, $file ) = @_;

	my $raw = read_file( $self->need_arg( $file, 'file' ), binmode => ':raw', err_mode => 'quiet' );
	if ( !defined($raw) ) {
		die( 'failed to read "' . $file . '"' . "\n" );
	}
	my $data = eval { JSON->new->utf8->decode($raw) };
	if ( !defined($data) ) {
		die( '"' . $file . '" is not valid JSON' . "\n" );
	}

	my %args = ( data => $data, types => $self->split_list( $opt->{only} ) );
	$args{replace} = JSON::true() if $opt->{replace};
	$args{dry_run} = JSON::true() if $opt->{dry_run};
	my $plan = $self->call( 'config.import', \%args );

	if ( $self->json_mode ) {
		$self->print_json($plan);
		return;
	}

	my @rows;
	foreach my $type ( sort( keys( %{$plan} ) ) ) {
		next if ref( $plan->{$type} ) ne 'HASH';
		foreach my $action (qw(create update delete skip)) {
			foreach my $what ( @{ $plan->{$type}{$action} } ) {
				push( @rows, { type => $type, action => $action, what => $what } );
			}
		}
		if ( $plan->{$type}{unchanged} ) {
			push( @rows, { type => $type, action => 'unchanged', what => $plan->{$type}{unchanged} } );
		}
	} ## end foreach my $type ( sort( keys( %{$plan} ) ) )
	if ( $plan->{dry_run} ) {
		print "dry run, nothing changed...\n";
	} else {
		print "imported...\n";
	}
	$self->print_table( columns => [ 'type', 'action', 'what' ], rows => \@rows );

	return;
} ## end sub action_import

1;
