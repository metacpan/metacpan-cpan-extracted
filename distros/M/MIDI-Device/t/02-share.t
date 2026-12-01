#!/usr/bin/env perl
use v5.40;
use Data::Dumper::Compact qw(ddc);
use File::Basename qw(fileparse);
use Test::More;

use_ok 'MIDI::Device';

my @files = sort glob 'share/*.yml';
plan skip_all => 'no share/*.yml files (run from the distribution root)'
    unless @files;

# Every shipped device file must be loadable and sane.
for my $file (@files) {
    my ($name) = fileparse($file, '.yml');
    subtest "$name (sanity)" => sub {
        my $obj = MIDI::Device->new(name => $name);

        ok length($obj->manufacturer // ''), 'has a manufacturer';
        ok length($obj->port_in  // ''),     'has an input port';
        ok length($obj->port_out // ''),     'has an output port';

        is ref($obj->cc), 'ARRAY', 'control_change is a list';

        my @bad = grep {
            !(   defined $_->{number}
              && $_->{number} =~ /\A\d+\z/
              && $_->{number} <= 127
              && length($_->{note} // ''))
        } $obj->cc->@*;
        is scalar(@bad), 0, 'every cc has a number (0 .. 127) and a note'
            or diag explain \@bad;

        if (my $range = $obj->note_on) {
            cmp_ok $range->{min}, '<=', $range->{max}, 'note_on min <= max';
        }
    };
}

# Spot checks of specific devices (skipped if the file isn't there).
my %known = (
    'hpd-15' => {
        manufacturer => 'Roland',
        port         => 'generic',
        first_cc     => { note => 'Bank Select', number => 0 },
        find         => [ pan => [{ note => 'Panpot (PAN knob)', number => 10 }] ],
    },
    'volca-drum' => {
        manufacturer => 'Korg',
        port         => 'generic',
        first_cc     => { note => 'Pan', number => 10 },
        note_on      => { min => 60, max => 69 },
    },
    microkorg => {
        manufacturer => 'Korg',
        port         => 'generic',
        first_cc     => { note => 'Modulation Depth (MOD Wheel)', number => 1 },
        note_on      => { min => 0, max => 127 },
    },
    'se-02' => {
        manufacturer => 'Roland',
        port         => 'SE-02',
        first_cc     => { number => 5, note => 'Glide Time' },
        note_on      => { min => 0, max => 127 },
        find         => [ cutoff => [{ number => 74, note => 'Filter Cutoff Frequency' }] ],
    },
    'sh-4d' => {
        manufacturer => 'Roland',
        port         => 'SH-4d',
        first_cc     => { number => 21, note => 'Pitch' },
        note_on      => { min => 0, max => 127 },
        cc_count     => 32,
        find         => [ cutoff => [{ number => 74, note => 'Filter Cutoff' }] ],
    },
);

for my $name (sort keys %known) {
    my $want = $known{$name};
    SKIP: {
        skip "no share/$name.yml", 1 unless -e "share/$name.yml";
        subtest $name => sub {
            my $obj = MIDI::Device->new(name => $name);

            is $obj->name,         $name,                 'name';
            is $obj->manufacturer, $want->{manufacturer}, 'manufacturer';
            is $obj->port_in,      $want->{port},         'port_in';
            is $obj->port_out,     $want->{port},         'port_out';
            is_deeply $obj->cc->[0], $want->{first_cc},   'first cc';

            is_deeply $obj->note_on, $want->{note_on}, 'note_on'
                if exists $want->{note_on};
            is scalar($obj->cc->@*), $want->{cc_count}, 'cc count'
                if exists $want->{cc_count};
            if (my $find = $want->{find}) {
                my ($search, $expected) = @$find;
                is_deeply $obj->find('control_change', $search), $expected,
                    "find '$search'";
            }
        };
    }
}

done_testing;