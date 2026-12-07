#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 339;

use_ok('SIRTX::Datecode');
use_ok('DateTime');
use_ok('Data::Identifier::Generate');

my $null = SIRTX::Datecode->null;

foreach my $vector (
    [iso8601 => '2031-04-05',   {year => 2031, month => 4, day => 5, time => undef, precision => 'day'}, utc => 0, null => 0],
    [iso8601 => '2031-04-05Z',  {year => 2031, month => 4, day => 5, time => undef, precision => 'day', ise => 'd6c6e3dd-0810-5741-b1f6-b5af0b6af138'}, utc => 1, null => 0],
    [iso8601 => '2031-04',      {year => 2031, month => 4, day => undef, time => undef, precision => 'month'}, utc => 0, null => 0],
    [iso8601 => '2031-04Z',     {year => 2031, month => 4, day => undef, time => undef, precision => 'month', ise => '54205c99-c934-59c2-951f-3c3e32919166'}, utc => 1, null => 0],
    [iso8601 => '2031',         {year => 2031, month => undef, day => undef, time => undef, precision => 'year'}, utc => 0, null => 0],
    [iso8601 => '2031Z',        {year => 2031, month => undef, day => undef, time => undef, precision => 'year', ise => '29198815-dc0f-51d0-9f6f-5fa2211d0852'}, utc => 1, null => 0],
    [datecode => 0,             {year => undef, month => undef, day => undef, time => undef, precision => 'null'}, utc => 0, null => 1],
    [datecode => 2,             {year => 1582, month => undef, day => undef, time => undef, precision => 'year', iso8601 => '1582'}, utc => 0, null => 0],
    [datecode => 3,             {year => 1582, month => undef, day => undef, time => undef, precision => 'year', iso8601 => '1582Z'}, utc => 1, null => 0],
    [datecode => 2598,          {year => 1980, month => undef, day => undef, time => undef, precision => 'year', iso8601 => '1980'}, utc => 0, null => 0],
    [datecode => 2599,          {year => 1980, month => undef, day => undef, time => undef, precision => 'year', iso8601 => '1980Z', ise => '0e18525a-5838-5022-97ef-bd7b485a8d15'}, utc => 1, null => 0],
    [datecode => 64884,         {year => 2115, month => undef, day => undef, time => undef, precision => 'year', iso8601 => '2115'}, utc => 0, null => 0],
    [datecode => 64885,         {year => 2115, month => undef, day => undef, time => undef, precision => 'year', iso8601 => '2115Z', ise => '2c32c6d6-6681-56fa-b4f3-69e47f01c4c1'}, utc => 1, null => 0],
    [epoch => 0,                {year => 1970, month => 1, day => undef, time => undef, precision => 'month', iso8601 => '1970-01Z', ise => 'f31a314b-9f91-5b6d-a643-32b9ba6efcf5'}, utc => 1, null => 0],
    [epoch => 1798761600,       {year => 2027, month => 1, day => 1, time => undef, precision => 'day', iso8601 => '2027-01-01Z', ise => 'a702c6fb-17fa-5c07-b4fb-712ca525e802'}, utc => 1, null => 0],
    [from => $null,             {year => undef, month => undef, day => undef, time => undef, precision => 'null'}, utc => 0, null => 1],
    [from => 'null',            {year => undef, month => undef, day => undef, time => undef, precision => 'null'}, utc => 0, null => 1],
    [from => DateTime->from_epoch(epoch => 1798761600), {year => 2027, month => 1, day => 1, time => undef, precision => 'day', iso8601 => '2027-01-01Z', ise => 'a702c6fb-17fa-5c07-b4fb-712ca525e802'}, utc => 1, null => 0],
    [from => Data::Identifier::Generate->date(1798761600), {year => 2027, month => 1, day => 1, time => undef, precision => 'day', iso8601 => '2027-01-01Z', ise => 'a702c6fb-17fa-5c07-b4fb-712ca525e802'}, utc => 1, null => 0],
    [from => '2027-01-01Z',     {year => 2027, month => 1, day => 1, time => undef, precision => 'day', iso8601 => '2027-01-01Z', ise => 'a702c6fb-17fa-5c07-b4fb-712ca525e802'}, utc => 1, null => 0],
) {
    my ($type, $v, $attr, %opts) = @{$vector};
    my $dc = SIRTX::Datecode->new($type => $v);
    isa_ok($dc, 'SIRTX::Datecode');

    if ($type eq 'iso8601' || $type eq 'datecode') {
        $attr->{$type} = $v;
    }

    is(scalar(eval {$dc->assert_16bit}), $dc, 'assert_16bit');

    if ($opts{utc}) {
        ok( $dc->is_utc, 'is_utc');
        ok(!$dc->is_floating, '!is_floating');
    } else {
        ok(!$dc->is_utc, '!is_utc');
        ok( $dc->is_floating, 'is_floating');
        $attr->{ise} //= undef;
    }

    foreach my $key (sort keys %{$attr}) {
        my $f = $dc->can($key);
        is(scalar(eval {$dc->$f()}), $attr->{$key}, $key);
    }

    if ($opts{null}) {
        ok($dc->eq($null), 'eq(null)');
        is($dc->cmp($null), 0, 'cmp(null)');
    } else {
        ok(!$dc->eq($null), '!eq(null)');
        ok($dc->cmp($null) > 0, '!cmp(null)');
        ok($null->cmp($dc) < 0, '!cmp(null) inverse');
    }

    is($dc->as('SIRTX::Datecode'), $dc, 'As itself is itself');

    if (defined $attr->{day}) {
        my $dt = $dc->as('DateTime');
        isa_ok($dt, 'DateTime');
    }

    if (defined $attr->{ise}) {
        my $di = $dc->as('Data::Identifier');
        isa_ok($di, 'Data::Identifier');
        ok($di->eq($attr->{ise}), 'ISE match via Data::Identifier');
    } else {
        my $di = eval {$dc->as('Data::Identifier')};
        is($di, undef, 'No Data::Identifier');
    }
}

exit 0;
