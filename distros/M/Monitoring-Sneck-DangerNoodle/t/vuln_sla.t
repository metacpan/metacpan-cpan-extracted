#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use Monitoring::Sneck::DangerNoodle;

my $dir = tempdir( CLEANUP => 1 );
open( my $fh, '>', "$dir/sla.yaml" ) or die $OS_ERROR;
print $fh qq{vuln_sla_high: 14\n};
close($fh);
my $dn = Monitoring::Sneck::DangerNoodle->new( config_file => "$dir/sla.yaml" );
is( $dn->config->{vuln_sla_critical}, 7,  'critical SLA default' );
is( $dn->config->{vuln_sla_high},     14, 'SLA set' );
is( $dn->config->{vuln_sla_unknown},  0,  'no SLA for unknown by default' );
open( $fh, '>', "$dir/bad.yaml" ) or die $OS_ERROR;
print $fh qq{vuln_sla_low: "soon"\n};
close($fh);
my $sla_error = '';

if (
    !eval {
        Monitoring::Sneck::DangerNoodle->new( config_file => "$dir/bad.yaml" );
        1;
    }
  )
{
    $sla_error = $EVAL_ERROR;
}
like(
    $sla_error,
    qr/"vuln_sla_low" in the config must be a number of days/,
    'SLA must be days'
);

SKIP: {
    skip( 'Monitoring::Sneck::DangerNoodle::Daemon failed to load', 9 )
      if !eval { require Monitoring::Sneck::DangerNoodle::Daemon; 1 };

    my $stats = Monitoring::Sneck::DangerNoodle::Daemon->can('_time_stats');
    is_deeply(
        $stats->( [ 600, 60, 120 ] ),
        { fixed => 3, mean => 260, median => 120, longest => 600 },
        'odd count'
    );
    is( $stats->( [ 60, 120, 600, 1000 ] )->{median}, 360,
        'even count median' );
    is_deeply(
        $stats->( [] ),
        { fixed => 0, mean => undef, median => undef, longest => undef },
        'nothing fixed'
    );

    my $daemon =
      bless( { dn => $dn }, 'Monitoring::Sneck::DangerNoodle::Daemon' );
    my $days = 86400;
    my %row  = ( severity => 'high', present => 1, age => 15 * $days );
    $daemon->_mark_overdue( \%row );
    is( $row{sla},     14, 'SLA from its severity' );
    is( $row{overdue}, 1,  'open past it' );
    %row = ( severity => 'high', present => 1, age => 13 * $days );
    $daemon->_mark_overdue( \%row );
    is( $row{overdue}, 0, 'within it' );
    %row = (
        severity     => 'high',
        present      => 1,
        age          => 15 * $days,
        exception_id => 3
    );
    $daemon->_mark_overdue( \%row );
    is( $row{overdue}, 0, 'covered by a exception' );
    %row = ( severity => 'Moderate', present => 1, age => 400 * $days );
    $daemon->_mark_overdue( \%row );
    is( $row{sla} . '/' . $row{overdue},
        '0/0', 'unknown severity has no SLA by default' );
    %row = ( severity => 'critical', present => 0, age => 30 * $days );
    $daemon->_mark_overdue( \%row );
    is( $row{overdue}, 0, 'removed is never overdue' );
} ## end SKIP:

done_testing;
