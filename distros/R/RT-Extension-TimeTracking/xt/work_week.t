use strict;
use warnings;

use RT::Extension::TimeTracking::Test tests => undef;
use Test::Warn;

use_ok('RT::Extension::TimeTracking');

my $user = RT::User->new(RT->SystemUser);
$user->Load(RT->SystemUser);

my $date = RT::Date->new(RT->SystemUser);
$date->SetToNow;

warning_like { RT::Extension::TimeTracking::WeekStartDate($user, $date, 'foo') }
    qr/Invalid TimeTrackingFirstDayOfWeek value/i, "Incorrect day of week";

$date->Set(Format => 'unknown', Value => '2014-01-12 00:00:00', Timezone => 'user' );
my ($ret, $start) = RT::Extension::TimeTracking::WeekStartDate($user, $date, 'Monday');
is( $start->ISO( Timezone => 'user'), '2014-01-06 00:00:00', "Got the previous Monday when passing Sunday");

$date->Set(Format => 'unknown', Value => '2014-01-13 00:00:00', Timezone => 'user' );
($ret, $start) = RT::Extension::TimeTracking::WeekStartDate($user, $date, 'Monday');
is( $start->ISO( Timezone => 'user'), '2014-01-13 00:00:00', "Got Monday when passing Monday");

$date->Set(Format => 'unknown', Value => '2014-01-14 00:00:00', Timezone => 'user' );
($ret, $start) = RT::Extension::TimeTracking::WeekStartDate($user, $date, 'Monday');
is( $start->ISO( Timezone => 'user'), '2014-01-13 00:00:00', "Got Monday when passing Tuesday");

$date->Set(Format => 'unknown', Value => '2014-01-14 00:00:00', Timezone => 'user' );
($ret, $start) = RT::Extension::TimeTracking::WeekStartDate($user, $date);
is( $start->ISO( Timezone => 'user'), '2014-01-13 00:00:00', "Got Monday as default when passing Tuesday");

my @tests = (
    [ 'Europe/Paris',        '2026-12-28', 'Monday', '2026-12-28 00:00:00', 'Monday when passing Monday' ],
    [ 'Europe/Paris',        '2026-12-30', 'Monday', '2026-12-28 00:00:00', 'Monday when passing Wednesday' ],
    [ 'Europe/Paris',        '2026-12-30 18:30:00', 'Monday', '2026-12-28 00:00:00', 'Monday when passing evening' ],
    [ 'Europe/Paris',        '2027-01-03', 'Monday', '2026-12-28 00:00:00', 'previous Monday when passing Sunday' ],
    [ 'Europe/Paris',        '2026-12-30', 'Sunday', '2026-12-27 00:00:00', 'Sunday when passing Wednesday' ],
    [ 'Europe/Paris',        '2027-03-31', 'Monday', '2027-03-29 00:00:00', 'Monday after DST starts on Sunday' ],
    [ 'Europe/Paris',        '2027-03-24', 'Sunday', '2027-03-21 00:00:00', 'Sunday before DST starts' ],
    [ 'Europe/Paris',        '2027-03-31', 'Sunday', '2027-03-28 00:00:00', 'Sunday that DST starts' ],
    [ 'Europe/Paris',        '2027-11-03', 'Sunday', '2027-10-31 00:00:00', 'Sunday that DST ends' ],
    [ 'Australia/Lord_Howe', '2026-10-07', 'Sunday', '2026-10-04 00:00:00', 'Sunday that 30-minute DST starts' ],
);

my %user;
for my $test (@tests) {
    my ( $tz, $input, $first_day, $expected, $name ) = @$test;
    $user{$tz} ||= RT::CurrentUser->new( RT::Test->load_or_create_user( Name => $tz, Timezone => $tz ) );
    $date = RT::Date->new( $user{$tz} );
    $date->Set( Format => 'unknown', Value => $input, Timezone => 'user' );
    ( $ret, $start ) = RT::Extension::TimeTracking::WeekStartDate( $user{$tz}, $date, $first_day );
    is( $start->ISO( Timezone => 'user' ), $expected, "$tz user got $name" );
}

@tests = (
    [ 'Europe/Paris',        '2027-03-22', 7,  '2027-03-29 00:00:00', 'midnight a week later across DST start' ],
    [ 'Europe/Paris',        '2027-10-25', 7,  '2027-11-01 00:00:00', 'midnight a week later across DST end' ],
    [ 'Europe/Paris',        '2027-03-29', -7, '2027-03-22 00:00:00', 'midnight a week earlier across DST start' ],
    [ 'Australia/Lord_Howe', '2026-10-01', 7,  '2026-10-08 00:00:00', 'midnight a week later across 30-minute DST' ],
    [ 'America/Santiago',    '2023-08-27', 7,  '2023-09-03 01:00:00', 'first hour of the day that has no midnight' ],
    [ 'America/Santiago',    '2023-09-03', 0,  '2023-09-03 01:00:00', 'the same day when it has no midnight' ],
    [ 'America/Santiago',    '2023-09-03', 7,  '2023-09-10 00:00:00', 'midnight a week after the day that has none' ],
);

for my $test (@tests) {
    my ( $tz, $input, $days, $expected, $name ) = @$test;
    $user{$tz} ||= RT::CurrentUser->new( RT::Test->load_or_create_user( Name => $tz, Timezone => $tz ) );
    $date = RT::Date->new( $user{$tz} );
    $date->Set( Format => 'unknown', Value => $input, Timezone => 'user' );
    $date->AddDays($days);
    RT::Extension::TimeTracking->SetDateToMidnightForDST($date);
    is( $date->ISO( Timezone => 'user' ), $expected, "$tz user got $name" );
}

done_testing();
