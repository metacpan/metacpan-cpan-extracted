# Test origin: AI
use Test2::V0;

use HTTP::Tiny;
use POSIX ();
use App::Yath::Command::recent;

my @urls;
my $mock = mock 'HTTP::Tiny' => (override => [get => sub { push @urls => $_[1]; return {success => 1, content => '[]'} }]);
my $yui  = mock {}           => (add      => [url => sub { 'http://ui.example.com/' }]);

is(App::Yath::Command::recent->get_from_http(undef, $yui, 'proj', 'alice', 20), [],                                             "The runs are read from the UI");
is(\@urls,                                                                      ['http://ui.example.com/recent/proj/alice/20'], "The count is part of the URL");

{
    # A POSIX zone string, which every platform's C library reads.
    local $ENV{TZ} = 'PST8PDT';
    POSIX::tzset();

    my $cmd = 'App::Yath::Command::recent';
    is($cmd->_format_added('2026-12-03T15:19:00Z'),    '2026-12-03 07:19am PST', "UTC ISO 8601 is shown in the local zone, with its name");
    is($cmd->_format_added('2026-07-04T00:05:09.25Z'), '2026-07-03 05:05pm PDT', "A summer time, with a fraction of a second");
    is($cmd->_format_added('2026-12-03 03:19pm'),      '2026-12-03 03:19pm',     "An older server's text is shown as it came");
    is($cmd->_format_added(undef),                     undef,                    "no time");
}
POSIX::tzset();

done_testing;
