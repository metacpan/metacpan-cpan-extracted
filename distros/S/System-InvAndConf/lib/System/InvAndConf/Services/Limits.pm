package System::InvAndConf::Services::Limits;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                              qw(-no_match_vars);
use System::InvAndConf::Area             qw();
use System::InvAndConf::Util             qw();
use System::InvAndConf::Services::Config qw();

=head1 NAME

System::InvAndConf::Services::Limits - the resource limits on services, jails, and users

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Services::Limits;

    my $limits = System::InvAndConf::Services::Limits->collect( services => [ 'nginx', 'postgresql' ] );
    # [ { subject_kind => 'service', subject => 'nginx', resource => 'memory', action => 'limit',
    #     amount => 2147483648, per => undef, source => 'systemd' } ]

=head1 DESCRIPTION

Reads the resource limits in force, one row per limit, a hash ref of...

- subject_kind :: C<service> for a systemd unit, or C<jail>, C<user>,
C<loginclass>, or C<process> for a rctl rule.

- subject :: The unit, jail, user, login class, or PID.

- resource :: C<memory>, C<cpu>, or C<tasks> for a unit, or the rctl
resource, such as C<memoryuse>, C<maxproc>, or C<pcpu>.

- action :: C<limit> for a unit, or the rctl action, C<deny>, C<log>,
C<devctl>, C<throttle>, or a signal such as C<sigkill>.

- amount :: Bytes for memory, a percent of one CPU for C<cpu> and
C<pcpu>, or a count.

- per :: The rctl per, such as C<process>, when a rule has one.

- source :: C<systemd> or C<rctl>.

Under systemd, C<MemoryMax>, C<CPUQuotaPerSecUSec>, and C<TasksMax> of
the services given are read with one C<systemctl show>, and only those
set are given, C<infinity> and a C<TasksMax> that is the manager's
default being left out. On FreeBSD, C<rctl> lists every rule loaded,
which needs C<kern.racct.enable=1>. Elsewhere, there are none.

Setting them is L<System::InvAndConf::Services::Config>.

=head1 METHODS

=head2 collect

Returns an array ref of the limits, see L</DESCRIPTION>, empty where
there is nothing to read them with. Dies if systemctl or rctl fails.

- services :: Array ref of the service names to ask systemd about.
Default :: none, so no limits under systemd

- os :: The OS, as C<$OSNAME>. Default :: C<$OSNAME>

    my $limits = System::InvAndConf::Services::Limits->collect( services => [ 'nginx', 'postgresql' ] );

=cut

sub collect {
	my ( $class, %opts ) = @_;

	if ( lc( $opts{os} // $OSNAME ) eq 'freebsd' ) {
		return [] if !defined( System::InvAndConf::Util::find_in_path('rctl') );
		my $output = System::InvAndConf::Util::run_command('rctl');
		die("rctl failed, is kern.racct.enable set?\n") if !defined($output);
		return System::InvAndConf::Services::Config::parse_rctl($output);
	}

	return [] if !defined( System::InvAndConf::Util::find_in_path('systemctl') );
	return [] if !-d System::InvAndConf::Util::root_path('/run/systemd/system');
	my @services = grep { defined($_) && $_ ne '' } @{ $opts{services} // [] };
	return [] if !@services;

	my $defaults = System::InvAndConf::Util::run_command( 'systemctl', 'show', '-p', 'DefaultTasksMax' );
	die("systemctl show failed\n") if !defined($defaults);
	my ($default_tasks) = $defaults =~ /^DefaultTasksMax=(\S+)/m;
	my $output
		= System::InvAndConf::Util::run_command( 'systemctl', 'show', '-p', 'Id,MemoryMax,CPUQuotaPerSecUSec,TasksMax',
			'--', @services );
	die("systemctl show failed\n") if !defined($output);

	return parse_systemctl_show( $output, $default_tasks );
} ## end sub collect

=head2 inventory

Returns the limits as the rows of an inventory, as
C<services.resource_limits> of the report, a late part, see
L<System::InvAndConf/Late parts>, what L</collect> gives for the
services of C<services.rows> of C<collected>, the report, as their
names are what systemd is asked about.

Takes C<collected> and C<os>. Without C<services.rows>, dies with the
error it was skipped for, or returns undef if there was none, see
L<System::InvAndConf::Area/needed>. Dies if systemctl or rctl fails.

    my $limits = System::InvAndConf::Services::Limits->inventory( collected => $report );

=cut

sub inventory {
	my ( $class, %opts ) = @_;

	my $rows = System::InvAndConf::Area::needed( $opts{collected}, 'services.rows' ) // return undef;

	return $class->collect( services => [ map { $_->{name} } @{$rows} ], os => $opts{os} );
}

=head1 FUNCTIONS

=head2 parse_systemctl_show

Parses C<systemctl show -p Id,MemoryMax,CPUQuotaPerSecUSec,TasksMax>
output for one or more units, blank lines between them, into limits.
Takes the output and the manager's C<DefaultTasksMax>, a C<TasksMax>
equal to it being the default, not a limit, so left out, as is anything
C<infinity>. The subject is the unit's C<Id> without C<.service>.

    parse_systemctl_show( "Id=nginx.service\nMemoryMax=2147483648\nCPUQuotaPerSecUSec=500ms\nTasksMax=4915\n", '4915' );
    # [ { subject_kind => 'service', subject => 'nginx', resource => 'memory', action => 'limit', amount => 2147483648, per => undef, source => 'systemd' },
    #   { subject_kind => 'service', subject => 'nginx', resource => 'cpu',    action => 'limit', amount => 50, per => undef, source => 'systemd' } ]

=cut

sub parse_systemctl_show {
	my ( $output, $default_tasks ) = @_;

	my @limits;
	foreach my $block ( split( /\n\s*\n/, $output // '' ) ) {
		my %property;
		foreach my $line ( split( /\n/, $block ) ) {
			next if $line !~ /\A([A-Za-z]+)=(.*)\z/;
			$property{$1} = $2;
		}
		next if !defined( $property{Id} ) || $property{Id} eq '';
		( my $subject = $property{Id} ) =~ s/\.service\z//;

		# What each resource is limited to, undef where it is not.
		my %amount
			= ( cpu => System::InvAndConf::Services::Config::cpu_quota_percent( $property{CPUQuotaPerSecUSec} ) );
		if ( ( $property{MemoryMax} // '' ) =~ /\A[0-9]+\z/ ) {
			$amount{memory} = $property{MemoryMax} + 0;
		}
		if ( ( $property{TasksMax} // '' ) =~ /\A[0-9]+\z/ && $property{TasksMax} ne ( $default_tasks // '' ) ) {
			$amount{tasks} = $property{TasksMax} + 0;
		}
		foreach my $resource ( grep { defined( $amount{$_} ) } qw(memory cpu tasks) ) {
			push(
				@limits,
				{
					subject_kind => 'service',
					subject      => $subject,
					resource     => $resource,
					action       => 'limit',
					amount       => $amount{$resource},
					per          => undef,
					source       => 'systemd',
				}
			);
		} ## end foreach my $resource ( grep { defined( $amount{...})})
	} ## end foreach my $block ( split( /\n\s*\n/, $output //...))

	return \@limits;
} ## end sub parse_systemctl_show

1;
