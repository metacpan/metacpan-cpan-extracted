use strict;
use warnings;
use Test::More;
use ExtUtils::CBuilder;
use File::Temp qw(tempdir);
use File::Copy qw(copy);
use lib 't';
use Server;
use PXDE::XCB;
my $server = Server->start;
my $x = PXDE::XCB->new(display => $server->display);
my $root = $x->screen->{root};
$x->select_input($root, 1<<19);
my $window = $x->create_window($root, 50, 50);
$x->select_input($window, (1<<17) | (1<<21) | (1<<15));
my $temp = tempdir(CLEANUP => 1);
copy('t/event-fixture.c', "$temp/fixture.c") or die $!;
my $cb = ExtUtils::CBuilder->new(quiet => 1);
my $obj = $cb->compile(source => "$temp/fixture.c", include_dirs => ['vendor']);
my $exe = $cb->link_executable(objects => $obj, extra_linker_flags => '-l:libxcb.so.1');
is(system($exe, $server->display, "$window"), 0, 'independent X11 event sender');
$x->get_geometry($root); # reads all earlier fixture events into XCB's queue
my @events;
while (my $event = $x->poll_event) { push @events, $event }
my %events = map { $_->{name} => $_ } @events;
for (qw(CreateNotify MapNotify UnmapNotify ConfigureNotify FocusIn FocusOut Expose Unknown)) {
    ok($events{$_}, "decoded $_");
}
is($events{ConfigureNotify}{x}, -17, 'signed coordinates');
is($events{ConfigureNotify}{width}, 200, 'configure width');
is($events{Unknown}{type}, 34, 'unsupported event opcode');
ok($events{Unknown}{synthetic}, 'unsupported event synthetic flag');
is(length($events{Unknown}{raw}), 32, 'unsupported event raw bytes');
$x->destroy_window($window);
my $destroy = $x->poll_event;
is($destroy->{name}, 'DestroyNotify', 'destroy event');
is($destroy->{window}, $window, 'destroyed ID');
$x->close;
done_testing;
