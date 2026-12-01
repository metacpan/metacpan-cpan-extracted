#!/usr/bin/env perl
use v5.40;
use lib 't/lib';
use Test::More;
use IO::Async::Loop ();

use_ok 'MIDI::ClockDaemon';
use_ok 'Test::FakeMidiOut';

# the exception as a string, or undef if the code lived
sub error_of ($code) {
    try {
        $code->();
        return undef;
    }
    catch ($e) {
        return "$e";
    }
}

subtest 'defaults' => sub {
    my $c = new_ok 'MIDI::ClockDaemon';
    is $c->bpm,        60,          'bpm';
    is $c->host,       '127.0.0.1', 'host';
    is $c->ppqn,       24,          'ppqn';
    is $c->send_clock, 1,           'send_clock';
    is $c->verbose,    0,           'verbose';
    is $c->port_num,   9000,        'port_num is the first port in the range';
    is_deeply $c->port_range, [ 9000 .. 9015 ], 'port_range';
    ok !defined $c->port_name, 'port_name is undefined';
    isa_ok $c->loop, 'IO::Async::Loop';
};

subtest 'constructor arguments are kept' => sub {
    my $loop = IO::Async::Loop->new;
    my $fake = Test::FakeMidiOut->new;
    my $c = new_ok 'MIDI::ClockDaemon' => [
        bpm        => 120,
        host       => '10.1.2.3',
        ppqn       => 96,
        send_clock => 0,
        verbose    => 1,
        port_name  => 'synth',
        port_num   => 9007,
        loop       => $loop,
        midi_out   => $fake,
    ];
    is $c->bpm,        120,        'bpm';
    is $c->host,       '10.1.2.3', 'host';
    is $c->ppqn,       96,         'ppqn';
    is $c->send_clock, 0,          'send_clock';
    is $c->verbose,    1,          'verbose';
    is $c->port_name,  'synth',    'port_name';
    is $c->port_num,   9007,       'port_num';
    is $c->loop,       $loop,      'loop is the one we gave';
    is $c->midi_out,   $fake,      'midi_out is the one we gave';
};

subtest 'port_num defaults to the first port of a custom range' => sub {
    my $c = MIDI::ClockDaemon->new(port_range => [ 9003, 9004 ]);
    is $c->port_num, 9003, 'port_num';
};

subtest 'tick_interval is 60 / (bpm * ppqn)' => sub {
    for my $case ([ 60, 1, 1 ], [ 120, 1, 0.5 ], [ 60, 24, 1 / 24 ], [ 120, 24, 1 / 48 ]) {
        my ($bpm, $ppqn, $want) = @$case;
        my $c = MIDI::ClockDaemon->new(bpm => $bpm, ppqn => $ppqn);
        cmp_ok abs($c->tick_interval - $want), '<', 1e-12,
            "bpm $bpm, ppqn $ppqn -> $want";
    }
};

subtest 'valid values are accepted' => sub {
    my @valid = (
        [ bpm        => 1 ],
        [ bpm        => 240 ],
        [ host       => '10.0.0.5' ],
        [ ppqn       => 96 ],
        [ send_clock => 0 ],
        [ send_clock => 1 ],
        [ verbose    => 0 ],
        [ verbose    => 1 ],
        [ port_num   => 9000 ],
        [ port_num   => 9015 ],
        [ port_range => [ 9001, 9002 ] ],
        [ port_name  => 'synth' ],
    );
    for my $case (@valid) {
        my ($attr, $value) = @$case;
        my $shown = ref $value ? ref $value : $value;
        is error_of(sub { MIDI::ClockDaemon->new($attr => $value) }), undef,
            "accepts $attr => $shown";
    }
};

subtest 'invalid values are rejected' => sub {
    # Only "it dies" is asserted: the exact wording comes from
    # Moo and Type::Tiny and is not part of this module's contract.
    my @invalid = (
        [ bpm        => 0 ],
        [ bpm        => -5 ],
        [ bpm        => 1.5 ],
        [ bpm        => 'fast' ],
        [ host       => 'localhost' ],
        [ host       => '999.1.1.1' ],
        [ host       => '' ],
        [ ppqn       => 0 ],
        [ ppqn       => 24.5 ],
        [ send_clock => 2 ],
        [ send_clock => 'yes' ],
        [ verbose    => 'maybe' ],
        [ port_num   => 0 ],
        [ port_num   => 'abc' ],
        [ port_range => 'nope' ],
        [ port_range => [8999] ],
        [ port_range => [9016] ],
        [ port_range => [ 9000, 'x' ] ],
        [ loop       => 'not a loop' ],
        [ loop       => {} ],
        [ midi_out   => bless({}, 'Not::A::MidiPort') ],
    );
    for my $case (@invalid) {
        my ($attr, $value) = @$case;
        my $shown = ref $value ? ref $value : "'$value'";
        ok error_of(sub { MIDI::ClockDaemon->new($attr => $value) }),
            "rejects $attr => $shown";
    }
};

subtest 'port_num must be in port_range' => sub {
    for my $port (8999, 9016) {
        like error_of(sub { MIDI::ClockDaemon->new(port_num => $port) }),
            qr/not in port_range/, "port_num $port is out of range";
    }
    like error_of(sub {
        MIDI::ClockDaemon->new(port_num => 9000, port_range => [ 9001, 9002 ])
    }), qr/not in port_range/, 'port_num outside a custom range';
};

subtest 'a worker needs a port_name' => sub {
    like error_of(sub { MIDI::ClockDaemon->new->invoke_worker(sub {}) }),
        qr/port_name is required/, 'invoke_worker croaks without port_name';
};

done_testing;