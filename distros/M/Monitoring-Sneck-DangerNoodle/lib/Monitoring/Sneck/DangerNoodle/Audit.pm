package Monitoring::Sneck::DangerNoodle::Audit;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use JSON;
use Digest::SHA                             qw(sha256_hex);
use Monitoring::Sneck::DangerNoodle::Syslog ();

=head1 NAME

Monitoring::Sneck::DangerNoodle::Audit - audit log to syslog

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Audit;

    my $audit = Monitoring::Sneck::DangerNoodle::Audit->new( config => $dn->config, process => 'daemon' );

    $audit->log( event => 'job.create', who => 'nss:jdoe', ok => 1, job_id => 42 );

=head1 DESCRIPTION

Sends an audit log to syslog, by default as C<dangernoodle_audit> to
the C<daemon> facility, for a SIEM to collect. Each entry is one JSON
object, with C<event>, C<process> (C<daemon> or C<endpoint>), C<pid>,
C<seq> (counting up from 0 for each process), and whatever else the
event has. Secret values and job details are never logged.

With C<audit_chain>, each entry also has C<hash>, the SHA-256 of the
previous entry's hash followed by this entry's JSON without the hash
field. Entry 0 is C<audit.start>. A missing C<seq> or a hash
that does not follow shows entries were lost or changed after leaving
DangerNoodle. A chain starts again whenever a process does.

Each entry is sent at a priority by what it is:

- warning :: Entries with C<denied> set (refused by the ACL) and
C<agent.auth> entries that are not ok.

- notice :: Sensitive reads, such as task output and config exports,
as the caller says via C<priority>.

- info :: Everything else.

=head1 CONFIG

- syslog_audit :: Log or not. Default :: true

- syslog_facility :: The facility. Default :: daemon

- syslog_audit_ident :: The ident. Default :: dangernoodle_audit

- audit_chain :: Hash chain the entries. Default :: true

=head1 METHODS

=head2 new

Returns the logger and logs C<audit.start>. Dies if C<config> or
C<process> is missing.

- config :: The config hash ref from L<Monitoring::Sneck::DangerNoodle>.

- process :: C<daemon> or C<endpoint>.

- sink :: Optional code ref called with each entry's JSON and priority
instead of sending it to syslog, for tests.

=cut

# Facilities syslog_facility may be.
our %FACILITIES = map { $_ => 1 } qw(auth authpriv daemon user local0 local1 local2 local3 local4 local5 local6 local7);

sub new {
	my ( $blank, %opts ) = @_;

	foreach my $required (qw(config process)) {
		if ( !defined( $opts{$required} ) ) {
			die( '"' . $required . '" not specified' );
		}
	}

	my $config = $opts{config};
	my $self   = {
		enabled  => $config->{syslog_audit} // 1,
		chain    => $config->{audit_chain}  // 1,
		process  => $opts{process},
		sink     => $opts{sink},
		ident    => $config->{syslog_audit_ident} // 'dangernoodle_audit',
		facility => $config->{syslog_facility}    // 'daemon',
		seq      => 0,
		hash     => '',
		json     => JSON->new->canonical(1),
	};
	bless $self;

	$self->log( event => 'audit.start' );

	return $self;
} ## end sub new

=head2 log

Logs an entry. Takes its fields as a hash, C<event> being required.
Undef fields are left out. C<priority> is not a field, but the syslog
priority to use instead of working it out. Never dies, as auditing must
not stop the work it records.

    $audit->log( event => 'task.finish', instance => 'www:web:web-01', task_id => 9, state => 'ok' );

=cut

sub log {    ## no critic (Subroutines::ProhibitBuiltinHomonyms)
	my ( $self, %fields ) = @_;

	return if !$self->{enabled};

	my $priority = delete( $fields{priority} );
	if ( !defined($priority) ) {
		$priority = 'info';
		my $event       = $fields{event} // '';
		my $failed_auth = 0;
		if ( $event eq 'agent.auth' && !$fields{ok} ) {
			$failed_auth = 1;
		}
		if ( $fields{denied} || $failed_auth ) {
			$priority = 'warning';
		}
	} ## end if ( !defined($priority) )
	my %entry;
	foreach my $field ( keys(%fields) ) {
		next if !defined( $fields{$field} );
		$entry{$field} = $fields{$field};
	}
	$entry{process} = $self->{process};
	$entry{pid}     = $PID;
	$entry{seq}     = $self->{seq};
	$self->{seq}++;
	if ( $self->{chain} ) {
		$entry{hash} = sha256_hex( $self->{hash} . $self->{json}->encode( \%entry ) );
		$self->{hash} = $entry{hash};
	}
	my $line = $self->{json}->encode( \%entry );

	eval {
		if ( defined( $self->{sink} ) ) {
			$self->{sink}->( $line, $priority );
		} else {
			Monitoring::Sneck::DangerNoodle::Syslog::send_line( $self->{ident}, $self->{facility}, $priority,
				$line );
		}
	};

	return;
} ## end sub log

=head1 FUNCTIONS

=head2 verify_chain

Checks entries of one process in order, as JSON strings. Returns undef
if the chain holds, or the seq of the first entry that breaks it.

    my $broken = Monitoring::Sneck::DangerNoodle::Audit::verify_chain(@lines);

=cut

sub verify_chain {
	my (@lines) = @_;

	my $json     = JSON->new->canonical(1);
	my $previous = '';
	my $expected = 0;
	foreach my $line (@lines) {
		my $entry = eval { $json->decode($line) };
		return $expected if ref($entry) ne 'HASH';
		my $hash = delete( $entry->{hash} ) // '';
		my $seq  = $entry->{seq};
		if ( !defined($seq) ) {
			return $expected;
		}
		if ( $seq != $expected ) {
			return $seq;
		}
		return $entry->{seq} if sha256_hex( $previous . $json->encode($entry) ) ne $hash;
		$previous = $hash;
		$expected++;
	} ## end foreach my $line (@lines)

	return undef;
} ## end sub verify_chain

1;
