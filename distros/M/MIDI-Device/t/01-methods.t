#!/usr/bin/env perl
use v5.40;
use File::Temp qw(tempdir);
use Test::Exception;
use Test::More;
use YAML::XS qw(DumpFile);

my $module = 'MIDI::Device';

use_ok $module;

can_ok $module, qw(
    cc find manufacturer module name note_on pitch_bend port_in port_out shared
);

# throwaway device files, so these tests don't depend on the shipped share/
my $dir = tempdir(CLEANUP => 1);

my %fixture = (
    'full-device' => {
        name               => 'Full Device',
        manufacturer       => 'Acme, Inc.',
        port               => { in => 'Acme In', out => 'Acme Out' },
        note_on            => { min => 36, max => 60 },
        pitch_wheel_change => { min => 0, max => 16383 },
        control_change     => [
            { number => 1,  note => 'Modulation' },
            { number => 10, note => 'Pan' },
            { number => 11, note => 'Pan Spread' },
            { number => 42, note => 'Switch', off => 0, on => 127 },
        ],
    },
    'bare-device' => { name => 'Bare' },
);
DumpFile("$dir/$_.yml", $fixture{$_}) for keys %fixture;

open my $fh, '>', "$dir/broken.yml" or die "Can't write broken.yml: $!\n";
print {$fh} "foo: [unclosed\n";
close $fh;

sub device ($name, %args) {
    return $module->new(name => $name, shared => "$dir/", %args);
}

subtest constructor => sub {
    throws_ok { $module->new } qr/name/, 'name is required';

    throws_ok { device('foo') } qr/doesn't exist/, 'bogus device';
    throws_ok { device('nope') } qr/\Q$dir\E\/nope\.yml doesn't exist/,
        'the error names the missing file';

    dies_ok { device('broken') } 'malformed YAML dies';

    my $obj = device('full-device');
    is $obj->module, 'MIDI::Device', 'default module';
    is $obj->shared, "$dir/",        'shared directory';

    $obj = device('full-device', module => 'MIDI::Device::Custom');
    is $obj->module, 'MIDI::Device::Custom', 'module can be set';

    lives_ok { $obj = device('') } 'an empty name is allowed';
    is $obj->manufacturer, undef, 'an empty name loads no metadata';
};

subtest 'full device' => sub {
    my $obj = new_ok $module => [ name => 'full-device', shared => "$dir/" ];

    is $obj->name,         'full-device', 'name is the one given';
    is $obj->manufacturer, 'Acme, Inc.',  'manufacturer';
    is $obj->port_in,      'Acme In',     'port_in';
    is $obj->port_out,     'Acme Out',    'port_out';
    is_deeply $obj->note_on,    { min => 36, max => 60 },     'note_on';
    is_deeply $obj->pitch_bend, { min => 0,  max => 16383 }, 'pitch_bend';

    my $ccs = $obj->cc;
    is scalar($ccs->@*), 4, 'cc count';
    is_deeply $ccs->[0], { number => 1, note => 'Modulation' }, 'first cc';
    is_deeply $ccs->[3], { number => 42, note => 'Switch', off => 0, on => 127 },
        'cc value attributes are kept';
};

subtest 'bare device (name only)' => sub {
    my $obj = device('bare-device');

    is $obj->manufacturer, undef, 'no manufacturer';
    is $obj->port_in,      undef, 'no port_in';
    is $obj->port_out,     undef, 'no port_out';
    is $obj->note_on,      undef, 'no note_on';
    is $obj->pitch_bend,   undef, 'no pitch_bend';
    is $obj->find('control_change', 'pan'), undef, 'find without the section';
};

subtest find => sub {
    my $obj = device('full-device');

    is_deeply $obj->find('control_change', 'spread'),
        [ { number => 11, note => 'Pan Spread' } ], 'a single match';

    is_deeply $obj->find('control_change', 'pan'),
        [ { number => 10, note => 'Pan' }, { number => 11, note => 'Pan Spread' } ],
        'several matches, in file order';

    is_deeply $obj->find('control_change', 'PAN'),
        $obj->find('control_change', 'pan'), 'case-insensitive';

    is_deeply $obj->find('control_change', 'switch'),
        [ { number => 42, note => 'Switch', off => 0, on => 127 } ],
        'matches keep their value attributes';

    is_deeply $obj->find('control_change', 'no such thing'), [],
        'no match is an empty list';

    my $got = $obj->find('bogus', 'pan');
    is $got, undef, 'unknown section';
};

subtest 'regressions' => sub {
    my $obj = device('full-device');

    lives_ok { $obj->find('control_change', 'Pan (') }
        'regex metacharacters in a search are literal';
    is_deeply $obj->find('control_change', 'Pan.'), [],
        '"." is not a wildcard';

    is_deeply device('bare-device')->cc, [], 'cc is a list even when absent';

    lives_ok { $module->new(name => 'full-device', shared => $dir) }
        'a shared directory without a trailing slash works';
};

done_testing;