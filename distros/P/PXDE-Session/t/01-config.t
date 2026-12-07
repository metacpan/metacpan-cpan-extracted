use v5.36;
use Test::More;
use File::Temp qw(tempdir);
use PXDE::Session::Config;
my $c = PXDE::Session::Config->new;
is_deeply($c->window_manager, ['xfwm4'], 'default manager');
is($c->shutdown_timeout, 5, 'default timeout');
is($c->service_command, undef, 'service disabled by default');
my $with_service = PXDE::Session::Config->new(
    service_command => ['pxde-service', '--icon-theme', 'Tango']);
my $service = $with_service->service_command;
push @$service, '--help';
is_deeply($with_service->service_command, ['pxde-service', '--icon-theme', 'Tango'],
    'service command is copied');
is_deeply($with_service->as_hash->{service_command}, $with_service->service_command,
    'service command exported');
my $cmd = $c->window_manager;
push @$cmd, '--replace';
is_deeply($c->window_manager, ['xfwm4'], 'command is copied');
for my $bad ({extra => 1}, {window_manager => []},
    {window_manager => ['']}, {window_manager => ['x', undef]},
    {window_manager => ["x\0"]}, {shutdown_timeout => 0},
    {shutdown_timeout => 61}, {shutdown_timeout => 'NaN'}, {service_command => []},
    {service_command => 'pxde-service'}, {service_command => ['']},
    {service_command => ['pxde-service', undef]}) {
    ok(!eval { PXDE::Session::Config->new(%$bad); 1 }, 'reject bad setting');
}
is_deeply($c->components, [], 'no components by default');
my $components = PXDE::Session::Config->new(components => [
    {name => 'panel', command => ['pxde-panel', '--service']},
    {name => 'desktop', command => ['desktop-program']},
]);
my $copy = $components->components;
$copy->[0]{command}[0] = 'changed';
is_deeply($components->components, [
    {name => 'panel', command => ['pxde-panel', '--service']},
    {name => 'desktop', command => ['desktop-program']},
], 'ordered component list is copied');
for my $bad (undef, {}, [ {} ], [{name => 'service', command => ['x']}],
    [{name => 'bad name', command => ['x']}], [{name => 'x', command => []}],
    [{name => 'x', command => ['x'], extra => 1}],
    [{name => 'x', command => ['x']}, {name => 'x', command => ['y']}]) {
    ok(!eval { PXDE::Session::Config->new(components => $bad); 1 }, 'reject bad components');
}
my $dir = tempdir(CLEANUP => 1);
local $ENV{HOME} = $dir;
local $ENV{XDG_CONFIG_HOME} = 'relative';
is(PXDE::Session::Config->default_path, "$dir/.config/pxde/session.json", 'fallback path');
local $ENV{XDG_CONFIG_HOME} = "$dir/custom";
is(PXDE::Session::Config->default_path, "$dir/custom/pxde/session.json", 'XDG path');
my $path = "$dir/session.json";
for my $case (
    ['{"window_manager":["mock","a b"],"shutdown_timeout":0.25}', 1],
    ['[]', 0], ['{', 0], ['{"unknown":1}', 0],
    [' ' x 65_537, 0]) {
    open my $fh, '>:raw', $path or die $!;
    print {$fh} $case->[0];
    close $fh or die $!;
    my $cfg = eval { PXDE::Session::Config->load($path) };
    is(!!$cfg, !!$case->[1], 'file validation');
    if ($cfg) {
        is_deeply($cfg->window_manager, ['mock', 'a b'], 'argument with space');
        is($cfg->shutdown_timeout, 0.25, 'fractional timeout');
    }
}
ok(!eval { PXDE::Session::Config->load("$dir/missing"); 1 }, 'missing file rejected');
is($c->autostart, 0, 'autostart defaults off');
is_deeply($c->autostart_terminal, ['xterm', '-e'], 'default terminal prefix');
ok(!eval { PXDE::Session::Config->new(autostart => 'yes'); 1 }, 'invalid autostart rejected');
ok(!eval { PXDE::Session::Config->new(autostart_terminal => []); 1 }, 'invalid terminal rejected');
my $recovery = PXDE::Session::Config->new(components => [
    {name => 'panel', command => ['pxde-panel'], restart_limit => 3, restart_delay => 0.5},
]);
is_deeply($recovery->components, [
    {name => 'panel', command => ['pxde-panel'], restart_limit => 3, restart_delay => 0.5},
], 'restart settings exported');
for my $bad ({restart_limit => -1}, {restart_limit => 11}, {restart_limit => 1.5},
    {restart_limit => undef}, {restart_delay => 0}, {restart_delay => 61},
    {restart_delay => 'fast'}, {restart_delay => undef}) {
    ok(!eval { PXDE::Session::Config->new(components => [
        {name => 'panel', command => ['x'], %$bad}
    ]); 1 }, 'reject invalid restart settings');
}
done_testing;
