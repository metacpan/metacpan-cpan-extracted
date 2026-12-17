package System::InvAndConf::Audit;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use Digest::SHA              qw(sha256_hex);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Audit - the audit subsystem, whether it is on and which rules it has, for Linux and FreeBSD

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The inventory sections this area gives, by name, see
# System::InvAndConf/Sections.
our %SECTIONS = (
	audit => {
		path   => 'audit',
		fields => {
			daemon        => 'text',
			running       => 'boolean',
			enabled       => 'boolean',
			immutable     => 'boolean',
			failure       => 'text',
			backlog_limit => 'bigint',
			rules         => 'bigint',
			rules_sha256  => 'hex_digest',
			flags         => 'text',
			naflags       => 'text',
		},
		# There is only ever the one.
		key => [],
		max => 1,
	},
);

# Linux's failure modes, by the number auditctl -s gives.
our %FAILURE_MODES = ( 0 => 'silent', 1 => 'printk', 2 => 'panic' );

=head1 SYNOPSIS

    use System::InvAndConf::Audit;

    my $audit = System::InvAndConf::Audit->collect;
    # { daemon => 'auditd', running => 1, enabled => 1, immutable => 0, failure => 'printk',
    #   backlog_limit => 8192, rules => 12, rules_sha256 => '9f86d0...', flags => undef, naflags => undef }

=head1 DESCRIPTION

Reports whether the kernel's auditing is on, as C<audit> of the report
of L<System::InvAndConf/collect>, and a hash of its rules, so hosts
whose rules drifted from the rest stand out without shipping the rules
themselves. What is audited, the trail, is left to log collection.

Linux reads C<auditctl -s> and C<auditctl -l>, so needs root. FreeBSD
reads C</etc/security/audit_control> and C</etc/security/audit_user>,
and checks the pid in C</var/run/auditd.pid>, as there the kernel only
audits while auditd runs.

=head1 METHODS

=head2 collect

Returns a hash ref of...

- daemon :: C<auditd>, or undef if it is not installed, in which case
C<running> and C<enabled> are 0, C<rules> 0, and the rest undef.

- running :: 1 if auditd runs, else 0.

- enabled :: 1 if the kernel audits, else 0. On FreeBSD, the same as
C<running>.

- immutable :: Linux only, 1 if the rules are locked until reboot,
C<enabled 2>, else 0. Undef on FreeBSD.

- failure :: Linux only, what the kernel does when it can not audit,
C<silent>, C<printk>, or C<panic>, or undef if not known.

- backlog_limit :: Linux only, how many audit buffers may wait.

- rules :: How many rules. On Linux the lines of C<auditctl -l>, on
FreeBSD the users of C<audit_user> plus one for the C<flags> of
C<audit_control>, if set.

- rules_sha256 :: The SHA256, in hex, of the rules, C<auditctl -l> on
Linux, and C<audit_control> then C<audit_user> on FreeBSD, comments and
blank lines dropped. Undef without rules.

- flags, naflags :: FreeBSD only, the C<flags> and C<naflags> of
C<audit_control>, what is audited for users and for events no user is
tied to, such as C<lo,aa>.

Takes C<os>, as C<$OSNAME>, to read as another OS, for tests. Dies if
the OS is not supported, or if C<auditctl> is there but fails, as when
not root.

    my $audit = System::InvAndConf::Audit->collect( os => 'freebsd' );

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $os    = $opts{os} // $OSNAME;
	my %audit = (
		daemon        => undef,
		running       => 0,
		enabled       => 0,
		immutable     => undef,
		failure       => undef,
		backlog_limit => undef,
		rules         => 0,
		rules_sha256  => undef,
		flags         => undef,
		naflags       => undef,
	);

	if ( $os eq 'linux' ) {
		return \%audit if !defined( System::InvAndConf::Util::find_in_path('auditctl') );
		$audit{daemon} = 'auditd';

		my $status = System::InvAndConf::Util::run_command( 'auditctl', '-s' );
		die( 'auditctl -s failed' . "\n" ) if !defined($status);
		my %settings;
		foreach my $line ( split( /\n/, $status ) ) {
			next if $line !~ /\A(\S+)\s+(\S+)/;
			$settings{$1} = $2;
		}
		my $enabled = $settings{enabled} // 0;
		$audit{enabled}       = $enabled                ? 1 : 0;
		$audit{immutable}     = $enabled eq '2'         ? 1 : 0;
		$audit{running}       = ( $settings{pid} // 0 ) ? 1 : 0;
		$audit{failure}       = $FAILURE_MODES{ $settings{failure} // '' };
		$audit{backlog_limit} = $settings{backlog_limit};

		my $rule_text = System::InvAndConf::Util::run_command( 'auditctl', '-l' );
		die( 'auditctl -l failed' . "\n" ) if !defined($rule_text);
		my @rules = grep { $_ ne '' && $_ ne 'No rules' } split( /\n/, $rule_text );
		$audit{rules}        = scalar(@rules);
		$audit{rules_sha256} = sha256_hex( join( "\n", @rules ) . "\n" ) if @rules;
	} elsif ( $os eq 'freebsd' ) {
		return \%audit if !defined( System::InvAndConf::Util::find_in_path('auditd') );
		$audit{daemon} = 'auditd';

		my $pid = System::InvAndConf::Util::read_root('/var/run/auditd.pid') // '';
		# EPERM is a running process this user may not signal.
		if ( $pid =~ /\A([0-9]+)/ && ( kill( 0, $1 ) || $OS_ERROR{EPERM} ) ) {
			$audit{running} = 1;
			$audit{enabled} = 1;
		}

		# both files without comments, blank lines, or trailing whitespace
		my %lines;
		foreach my $file (qw(audit_control audit_user)) {
			my $text = System::InvAndConf::Util::read_root( '/etc/security/' . $file ) // '';
			$lines{$file} = [];
			foreach my $line ( split( /\n/, $text ) ) {
				$line =~ s/#.*//;
				$line =~ s/\s+\z//;
				push( @{ $lines{$file} }, $line ) if $line ne '';
			}
		}
		foreach my $line ( @{ $lines{audit_control} } ) {
			if ( $line =~ /\A(flags|naflags):\s*(.*)\z/ ) {
				$audit{$1} = $2 eq '' ? undef : $2;
			}
		}
		$audit{rules} = scalar( @{ $lines{audit_user} } );
		$audit{rules}++ if defined( $audit{flags} );
		if ( $audit{rules} ) {
			$audit{rules_sha256}
				= sha256_hex( join( "\n", @{ $lines{audit_control} }, @{ $lines{audit_user} } ) . "\n" );
		}
	} else {
		die( $class . ' is not supported on ' . $os . "\n" );
	}

	return \%audit;
} ## end sub collect

1;
