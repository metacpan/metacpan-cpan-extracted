use strict;
use warnings;

BEGIN {
    # 15:00 in Europe/Paris on the Sunday DST starts
    use constant TIME => 1806238800;
    use Test::MockTime 'set_fixed_time';
    set_fixed_time(TIME);

    use RT::Extension::TimeTracking::Test
        tests  => undef,
        config => "use Test::MockTime 'set_fixed_time'; set_fixed_time(" . TIME . ");"
            . q{Set($TimeTrackingFirstDayOfWeek, 'Sunday');};
}

my ( $url, $m ) = RT::Test->started_ok;

my %mech;
for my $tz ( 'Europe/Paris', 'America/Santiago', 'Australia/Sydney' ) {
    my $user = RT::Test->load_or_create_user( Name => $tz, Password => 'password', Timezone => $tz );
    ok( RT::Test->add_rights( { Principal => $user, Right => 'SuperUser' } ), "Granted SuperUser to $tz user" );
    $mech{$tz} = RT::Test::Web->new;
    ok( $mech{$tz}->login( $tz, 'password' ), "Logged in as $tz user" );
}

sub ticket_worked_on {
    my $date   = shift;
    my $ticket = RT::Test->create_ticket( Queue => 'General', Subject => "Worked on $date" );
    my ( $ret, $msg, $txn ) = $ticket->Comment( Content => 'Work', TimeTaken => 30 );
    ok( $ret, "Worked on ticket " . $ticket->Id );
    ( $ret, $msg ) = $txn->AddCustomFieldValue( Field => 'Worked Date', Value => $date );
    ok( $ret, "Set Worked Date to $date" );
    return $ticket->Id;
}

sub found_ticket {
    my $mech = shift;
    my $id   = shift;
    return $mech->find_link( url_regex => qr{/Ticket/Display\.html\?id=$id$} ) ? 1 : 0;
}

diag "Default dates on the day DST starts";
{
    $m = $mech{'Europe/Paris'};
    $m->get_ok("$url/Tools/MyWeek.html");
    $m->form_with_fields('Date');
    is( $m->value('Date'), '2027-03-28', 'My Week defaults to today' );
    my @days = $m->content =~ m{<h4>([^<]+)</h4>}g;
    is( scalar @days, 7,                  'My Week shows 7 days' );
    is( $days[0],     'Sun, 28 Mar 2027', 'My Week starts today' );

    $m->get_ok("$url/Tools/TimeSearch.html");
    $m->form_with_fields('EndDate');
    is( $m->value('StartDate'), '2027-03-28', 'Time Search starts today' );
    is( $m->value('EndDate'),   '2027-03-28', 'Time Search ends today' );
}

diag "Time Search ending on the day DST ends";
{
    my $before = ticket_worked_on('2027-10-30');
    my $on     = ticket_worked_on('2027-10-31');
    my $after  = ticket_worked_on('2027-11-01');

    $m = $mech{'Europe/Paris'};
    $m->get_ok("$url/Tools/TimeSearch.html?Query=id>0&StartDate=2027-10-30&EndDate=2027-10-31&DoSearch=1");
    ok( found_ticket( $m, $before ), 'Found ticket worked on the day before the end date' );
    ok( found_ticket( $m, $on ),     'Found ticket worked on the end date' );
    ok( !found_ticket( $m, $after ), 'No ticket worked on the day after the end date' );
}

diag "Time Search starting on a day that has no midnight";
{
    my $before = ticket_worked_on('2023-09-02');
    my $on     = ticket_worked_on('2023-09-03');

    $m = $mech{'America/Santiago'};
    $m->get_ok("$url/Tools/TimeSearch.html?Query=id>0&StartDate=2023-09-03&EndDate=2023-09-04&DoSearch=1");
    ok( !found_ticket( $m, $before ), 'No ticket worked on the day before the start date' );
    ok( found_ticket( $m, $on ),      'Found ticket worked on the start date' );
}

diag "Dates entered on the day DST starts east of UTC";
{
    my $before = ticket_worked_on('2027-10-02');
    my $on     = ticket_worked_on('2027-10-03');

    $m = $mech{'Australia/Sydney'};
    $m->get_ok("$url/Tools/MyWeek.html?Date=2027-10-03");
    my @days = $m->content =~ m{<h4>([^<]+)</h4>}g;
    is( $days[0], 'Sun, 03 Oct 2027', 'My Week starts on the entered date' );

    $m->get_ok("$url/Tools/TimeSearch.html?Query=id>0&StartDate=2027-10-03&EndDate=2027-10-03&DoSearch=1");
    ok( !found_ticket( $m, $before ), 'No ticket worked on the day before the entered dates' );
    ok( found_ticket( $m, $on ),      'Found ticket worked on the entered dates' );
}

done_testing;
