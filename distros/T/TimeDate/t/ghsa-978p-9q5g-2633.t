use strict;
use warnings;
use Test::More;
use Time::Zone;
use Date::Format qw(time2str strftime);
use Date::Parse qw(str2time);
use Date::Language;
use File::Temp qw(tempdir);
use POSIX ();

# GHSA-978p-9q5g-2633: a zone string must never reach the C library as a file path,
# a language name must never load a module outside Date::Language::, and an
# unknown zone must not reach the formatted output.

# Record every TZ value that Time::Zone hands to tzset().
my @tzset_seen;
{
    no warnings 'redefine';
    my $real = \&Time::Zone::tzset;
    *Time::Zone::tzset = sub { push @tzset_seen, $ENV{TZ}; $real->() };
}

# (3) a zone that is a path, or that walks out of the zoneinfo tree, never reaches tzset()
for my $zone ('/tmp/f', '/etc/passwd', ':/etc/passwd', '../../../etc/passwd',
              'Europe/../../../etc/passwd', ':../etc/passwd', 'Europe/..', "Europe/Paris\n") {
    @tzset_seen = ();
    my $off = tz_offset($zone);
    ok(!defined $off, "tz_offset rejects " . _show($zone));
    ok(!grep({ defined && $_ eq $zone } @tzset_seen), "tz_offset never sets TZ to " . _show($zone));

    @tzset_seen = ();
    my $name = tz2zone($zone);
    ok(!defined $name, "tz2zone rejects " . _show($zone));
    ok(!grep({ defined && $_ eq $zone } @tzset_seen), "tz2zone never sets TZ to " . _show($zone));

    @tzset_seen = ();
    my $t = str2time("2024-01-15 12:00:00", $zone);
    ok(!grep({ defined && $_ eq $zone } @tzset_seen), "str2time never sets TZ to " . _show($zone));
}

# Valid IANA names still work (where the platform has tzset(), GH#149).
SKIP: {
    skip "POSIX::tzset not implemented on $^O", 8 unless eval { POSIX::tzset(); 1 };
    for my $zone ('Etc/UTC', 'America/Chicago', 'America/Argentina/Buenos_Aires',
                  'America/Port-au-Prince', 'Etc/GMT+5', 'Etc/GMT-14', ':America/Chicago',
                  'EST5EDT,M3.2.0/2,M11.1.0') {
        @tzset_seen = ();
        tz_offset($zone);
        ok(scalar(grep { defined && $_ eq $zone } @tzset_seen), "tz_offset still passes $zone to tzset");
    }
}

# (3) end to end: a FIFO named as the zone returns at once instead of blocking in tzset().
SKIP: {
    skip "no FIFO or fork on $^O", 1 if $^O eq 'MSWin32';
    my $dir  = tempdir(CLEANUP => 1);
    my $fifo = "$dir/fifo";
    skip "mkfifo failed: $!", 1 unless POSIX::mkfifo($fifo, 0600);

    my $pid = fork();
    skip "fork failed: $!", 1 unless defined $pid;
    if ($pid == 0) {
        my $off = tz_offset($fifo);
        POSIX::_exit(defined $off ? 1 : 0);
    }
    my $done = 0;
    for (1 .. 100) {    # wait up to 10 s
        if (waitpid($pid, POSIX::WNOHANG()) == $pid) { $done = 1; last }
        select(undef, undef, undef, 0.1);
    }
    unless ($done) { kill 'KILL', $pid; waitpid($pid, 0) }
    ok($done && $? == 0, "tz_offset on a FIFO path returns undef without blocking");
}

# (1) a language name outside Date::Language:: never loads a module
{
    my $loaded_before = exists $INC{'Text/Abbrev.pm'};
    my $r = eval { time2str('%Y', 86400 * 365, undef, 'Text::Abbrev') };
    like($@, qr/Bad language/, "time2str croaks on a ::-qualified language");
    SKIP: {
        skip "Text::Abbrev already loaded", 1 if $loaded_before;
        ok(!exists $INC{'Text/Abbrev.pm'}, "time2str did not load Text::Abbrev");
    }

    eval { Date::Language->new('Text::Abbrev') };
    like($@, qr/Bad language/, "Date::Language->new croaks on a module outside Date::Language::");
    ok(!exists $INC{'Text/Abbrev.pm'}, "Date::Language->new did not load Text::Abbrev");

    is(time2str('%Y', 86400 * 365, 'UTC', 'English'), '1971', "bare language name still works");
    isa_ok(Date::Language->new('Date::Language::German'), 'Date::Language::German',
        "fully qualified Date::Language:: name");

    {
        package My::TestLang;
        our @ISA = ('Date::Language::English');
    }
    isa_ok(Date::Language->new('My::TestLang'), 'My::TestLang',
        "an already loaded Date::Language subclass");
    isa_ok(My::TestLang->new, 'My::TestLang', "a subclass called without an argument");
}

# (2) an unknown zone never reaches %Z verbatim, and is labelled as the UTC it is formatted in
{
    my $out = time2str("%a, %d %b %Y %T %Z", 1700000000, "EST\r\nX-Injected: 1");
    unlike($out, qr/[\r\n]/, "%Z output carries no CR/LF from the zone");
    unlike($out, qr/X-Injected/, "%Z output carries no text from an unknown zone");
    is($out, "Tue, 14 Nov 2023 22:13:20 UTC", "an unknown zone is formatted and labelled as UTC");

    is(time2str("%T %Z", 1700000000, "XYZ"), "22:13:20 UTC", "unknown abbreviation labelled UTC");
    is(time2str("%T %Z", 1700000000, "EST"), "17:13:20 EST", "known abbreviation unchanged");
    is(time2str("%T %z", 1700000000, "+0530"), "03:43:20 +0530", "numeric offset unchanged");

    my @lt = localtime(1700000000);
    my $s = strftime("%T %Z", @lt, "EST\r\nX-Injected: 1");
    unlike($s, qr/[\r\n]|X-INJECTED/i, "strftime %Z carries no text from an unknown zone");
    like($s, qr/ UTC\z/, "strftime labels an unknown zone UTC");
    like(strftime("%Z", @lt, "EST"), qr/\AEST\z/, "strftime known abbreviation unchanged");
}

done_testing;

sub _show { my $s = shift; $s =~ s/\n/\\n/g; "'$s'" }
