use v5.36;
use Test::More;
use File::Temp qw(tempdir);
use PXDE;
use PXDE::Setup;
use JSON::PP ();
my $req = PXDE->requirements;
is($req->{'PXDE::XCB'}, '0.002', 'current XCB baseline');
is($req->{'Linux::Event'}, '0.121', 'signal mask fix required');
is(scalar keys %$req, 10, 'full dependency list');
delete $req->{'PXDE::Session'};
ok(PXDE->requirements->{'PXDE::Session'}, 'returns a fresh copy');
my $tmp = tempdir(CLEANUP => 1);
local $ENV{PATH} = $tmp;
my $exe = "$tmp/pxde";
open my $fh, '>', $exe or die $!;
print {$fh} "#!/bin/sh\nexit 0\n";
close $fh or die $!;
chmod 0700, $exe or die $!;
is(PXDE::Setup->find_program('pxde'), $exe, 'find absolute program');
is(PXDE::Setup->find_program('missing'), undef, 'missing program');
is(PXDE::Setup->find_program('./pxde'), undef, 'relative paths ignored');
local $ENV{HOME} = $tmp;
local $ENV{XDG_CONFIG_HOME} = "$tmp/config";
local $ENV{XDG_RUNTIME_DIR} = "$tmp";
chmod 0700, $tmp or die $!;
my $checks = PXDE::Setup->doctor;
ok(grep($_->{name} eq 'xfwm4' && !$_->{ok} && $_->{required}, @$checks), 'doctor reports missing required program');
ok(grep($_->{name} eq 'XDG_RUNTIME_DIR' && $_->{ok}, @$checks), 'runtime check');
SKIP: {
    skip 'Setup requires normal user and installed session module', 8
        if !$< || $< != $> || !eval { require PXDE::Session::Config; 1 };
    my $out = PXDE::Setup->setup(executable => $exe);
    is_deeply([map { $_->{status} } @$out], ['created', 'created'], 'creates both user files');
    my $cfg = "$tmp/config/pxde/session.json";
    my $desktop = "$tmp/config/pxde/pxde.desktop";
    ok(-f $cfg && -f $desktop, 'both files exist');
    is((stat($cfg))[2] & 0777, 0600, 'private settings');
    open my $in, '<', $cfg or die $!;
    my $settings = JSON::PP->new->decode(do { local $/; <$in> });
    close $in;
    is($settings->{x11}, 1, 'desktop defaults');
    is($settings->{components}[0]{name}, 'panel', 'panel default');
    open my $replace, '>', $cfg or die $!;
    print {$replace} "user settings\n";
    close $replace;
    $out = PXDE::Setup->setup(executable => $exe);
    is_deeply([map { $_->{status} } @$out], ['kept', 'kept'], 'repeat setup preserves both');
    open my $read, '<', $cfg or die $!;
    is(<$read>, "user settings\n", 'existing settings unchanged');
    close $read;
    unlink $desktop or die $!;
    symlink $cfg, $desktop or die $!;
    $out = PXDE::Setup->setup(executable => $exe);
    is($out->[1]{status}, 'kept', 'existing symlink is not followed');
}
is(PXDE::Setup::_load_error('PXDE::Missing', 'PXDE/Missing.pm', '0.001', undef,
    "Can't locate PXDE/Missing.pm in \@INC (\@INC entries checked: /private/path) at Setup.pm line 21.\n"),
    'Not installed (need 0.001)', 'missing module gets short message');
is(PXDE::Setup::_load_error('PXDE::XCB', 'PXDE/XCB.pm', '0.002', '0.001',
    "PXDE::XCB version 0.002 required--this is only version 0.001 at Setup.pm line 23.\n"),
    'Installed 0.001; need 0.002 or newer', 'old module gets short message');
like(PXDE::Setup::_load_error('PXDE::XCB', 'PXDE/XCB.pm', '0.002', undef,
    "Can't load XCB.so: libxcb.so.1: cannot open shared object file at XSLoader.pm line 10.\n"),
    qr/libxcb\.so\.1/, 'native loader failure remains visible');
my $error = PXDE::Setup::_load_error('PXDE::XCB', 'PXDE/XCB.pm', '0.002', undef,
    "Can't locate Other.pm in \@INC (\@INC entries checked: /private/path) at XCB.pm line 10.\n");
like($error, qr/Other\.pm/, 'missing transitive module remains visible');
unlike($error, qr{/private/path}, 'search paths are omitted');
done_testing;
