package System::InvAndConf::Logging;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use System::InvAndConf::Util qw();
use System::InvAndConf::Logging::Config;

=head1 NAME

System::InvAndConf::Logging - the syslog daemon, log rotation, and journald's settings, and what of them is managed, for Linux and FreeBSD

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Its config units, see System::InvAndConf/Extending.
our %AREA = ( configs => [ { key => 'logging', module => 'System::InvAndConf::Logging::Config' } ] );

# The inventory sections this area gives, by name, see
# System::InvAndConf/Sections.
our %SECTIONS = (
	logging => {
		path   => 'logging',
		fields => {
			syslog_daemon => 'text',
			rotator       => 'text',
			managed       => 'json',
			journald      => 'json',
		},
		# There is only ever the one.
		key => [],
		max => 1,
	},
);

=head1 SYNOPSIS

    use System::InvAndConf::Logging;

    my $logging = System::InvAndConf::Logging->collect;

    # setting it up
    use System::InvAndConf::Logging::Config;
    my $plan = System::InvAndConf::Logging::Config->plan( config => { journald => { SystemMaxUse => '2G' } } );
    my $result = System::InvAndConf::Logging::Config->apply($plan);

=head1 DESCRIPTION

Reports how logging is set up, for telling where it differs from what a
config of L<System::InvAndConf::Logging::Config> wants. That module
also sets it up.

=head1 METHODS

=head2 collect

Returns a hash ref of...

- syslog_daemon :: C<rsyslog>, C<syslog_ng>, or C<syslogd>, the one
running, or undef.

- rotator :: C<logrotate> or C<newsyslog>, or undef.

- managed :: A hash ref of C<remote>, C<journald>, and C<rotate>, each the
config its drop-in was made from, see
L<System::InvAndConf::Logging::Config/managed>, with C<remote_intact> and so on,
1 if the drop-in is still as made. A part without a drop-in is left out.

- journald :: A hash ref of journald's settings as it reads them, every
file of C<systemd-analyze cat-config systemd/journald.conf>, the last
setting of a name winning, or undef without journald.

Takes the options of L<System::InvAndConf::Logging::Config/facts>, and
for tests, C<facts>, those facts, and C<journald_text>, the output of
C<systemd-analyze cat-config systemd/journald.conf>.

    my $logging = System::InvAndConf::Logging->collect;
    # { syslog_daemon => 'rsyslog', rotator => 'logrotate', managed => { remote => [ ... ], remote_intact => 1 },
    #   journald => { SystemMaxUse => '2G' } }

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $facts = $opts{facts} // System::InvAndConf::Logging::Config->facts(%opts);
	my %managed;
	my @parts = (
		[ 'remote',   $facts->{daemon} ],
		[ 'journald', $facts->{journald} ? 'journald' : undef ],
		[ 'rotate',   $facts->{rotator} ],
	);
	foreach my $part (@parts) {
		my ( $kind, $name ) = @{$part};
		next if !defined($name);
		my $read = System::InvAndConf::Logging::Config::managed( $name, $facts->{dropins}{$name},
			$facts->{syslog_ng_source} );
		next if !defined($read);
		$managed{$kind} = $read->{config};
		$managed{ $kind . '_intact' } = $read->{intact};
	}

	my $journald;
	if ( $facts->{journald} ) {
		my $output = $opts{journald_text}
			// System::InvAndConf::Util::run_command( 'systemd-analyze', 'cat-config', 'systemd/journald.conf' );
		$journald = parse_journald($output) if defined($output);
	}

	return {
		syslog_daemon => $facts->{daemon},
		rotator       => $facts->{rotator},
		managed       => \%managed,
		journald      => $journald,
	};
} ## end sub collect

=head1 FUNCTIONS

=head2 parse_journald

Parses journald config text, files one after another as
C<systemd-analyze cat-config> gives them, into a hash ref of the
C<[Journal]> settings, the last of a name winning.

    parse_journald("[Journal]\n#Storage=auto\nSystemMaxUse=2G\n");    # { SystemMaxUse => '2G' }

=cut

sub parse_journald {
	my ($text) = @_;

	my %settings;
	my $section = '';
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line =~ /\A\s*(?:[#;]|\z)/;
		if ( $line =~ /\A\s*\[([^\]]+)\]/ ) {
			$section = $1;
			next;
		}
		next               if $section ne 'Journal';
		$settings{$1} = $2 if $line =~ /\A\s*([A-Za-z]+)\s*=\s*(.*?)\s*\z/;
	}

	return \%settings;
} ## end sub parse_journald

1;
